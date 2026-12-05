// La guía corta para activar «Avisos al instante» (Android, versión directa).
//
// Es una hoja de abajo (no una pantalla que bloquee). Cada paso se marca solo al volver de los ajustes
// del teléfono, leyendo el estado real; el «Inicio automático» de algunas marcas no se puede leer y la
// persona lo marca con «Ya lo hice». Al abrir Caudal sale como mucho una vez por sesión y nunca en la
// primera apertura; «Ahora no» la aparta 7 días y a la tercera ya no sale sola (queda en Ajustes ›
// Notificaciones). Si el modo estaba encendido y falta un permiso, sale un aviso suave «pausados».

import 'dart:async';

import 'package:flutter/material.dart';

import '../nucleo/notificaciones.dart';
import 'tema.dart';

/// Lo que hace la guía (se cambia en las pruebas).
class AccionesGuia {
  const AccionesGuia({
    required this.leerEstado,
    required this.pedirNotificaciones,
    required this.pedirBateria,
    required this.abrirInicio,
    required this.activar,
    this.leerInicioHecho = GuiaInstante.inicioHecho,
    this.marcarInicio = GuiaInstante.marcarInicio,
  });

  final Future<EstadoAvisos?> Function() leerEstado;
  final Future<void> Function() pedirNotificaciones;
  final Future<void> Function() pedirBateria;
  final Future<void> Function() abrirInicio;
  final Future<void> Function() activar;
  final Future<bool> Function() leerInicioHecho;
  final Future<void> Function(bool) marcarInicio;

  static AccionesGuia reales() => AccionesGuia(
        leerEstado: Novedades.estado,
        pedirNotificaciones: Novedades.pedirNotificaciones,
        pedirBateria: Novedades.pedirBateria,
        abrirInicio: Novedades.abrirInicioAutomatico,
        activar: () => Novedades.instante(true),
      );
}

/// Cómo se llama el ajuste en cada marca y qué tocar ahí (corto, sin jerga).
String ayudaInicio(String fabricante) {
  final f = fabricante.toLowerCase();
  if (f.contains('xiaomi') || f.contains('redmi') || f.contains('poco')) {
    return 'Busca Caudal y enciende «Inicio automático».';
  }
  if (f.contains('huawei') || f.contains('honor')) {
    return 'Busca Caudal, elige «Gestionar manualmente» y deja todo encendido.';
  }
  if (f.contains('oppo') || f.contains('realme') || f.contains('oneplus')) {
    return 'Busca Caudal y permite «Inicio automático» o «Actividad en segundo plano».';
  }
  if (f.contains('vivo') || f.contains('iqoo')) {
    return 'Busca Caudal y enciende «Inicio automático en segundo plano».';
  }
  if (f.contains('samsung')) {
    return 'En «Límites de uso en segundo plano», quita a Caudal de las apps en suspensión.';
  }
  return 'Busca Caudal y deja que funcione en segundo plano.';
}

class GuiaAvisosInstante extends StatefulWidget {
  const GuiaAvisosInstante({
    super.key,
    required this.acciones,
    this.soloFaltantes = false,
    this.alAhoraNo,
    this.alActivar,
  });

  final AccionesGuia acciones;

  /// Solo los pasos que faltan (cuando el modo ya estaba encendido y algo se quitó).
  final bool soloFaltantes;
  final VoidCallback? alAhoraNo;
  final VoidCallback? alActivar;

  @override
  State<GuiaAvisosInstante> createState() => _GuiaAvisosInstanteState();
}

class _GuiaAvisosInstanteState extends State<GuiaAvisosInstante> with WidgetsBindingObserver {
  EstadoAvisos? _estado;
  bool _inicioHecho = false;
  List<PasoGuia>? _pasos;
  bool _activando = false;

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

  // al volver de los ajustes del teléfono, las casillas se marcan solas
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_leer());
  }

  Future<void> _leer() async {
    final e = await widget.acciones.leerEstado() ?? const EstadoAvisos();
    final inicio = await widget.acciones.leerInicioHecho();
    if (!mounted) return;
    setState(() {
      _estado = e;
      _inicioHecho = inicio;
      // los pasos se fijan la primera vez (al marcarse no desaparecen: se ven con su casilla)
      _pasos ??= widget.soloFaltantes ? GuiaInstante.faltan(e, inicioHecho: inicio) : GuiaInstante.pasos(e);
    });
  }

  Future<void> _activar() async {
    setState(() => _activando = true);
    await widget.acciones.activar();
    if (!mounted) return;
    setState(() => _activando = false);
    widget.alActivar?.call();
  }

  @override
  Widget build(BuildContext context) {
    final e = _estado;
    final pasos = _pasos;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 18, 22, 14),
        child: e == null || pasos == null
            ? const SizedBox(height: 160, child: Center(child: CircularProgressIndicator()))
            : Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(color: C.acento.withValues(alpha: 0.16), shape: BoxShape.circle),
                    child: Icon(Icons.notifications_active_rounded, color: C.acento, size: 26),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      widget.soloFaltantes ? 'Vuelve a recibir tus avisos al momento' : 'Entérate al momento cuando te escriban',
                      style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, height: 1.2),
                    ),
                  ),
                ]),
                const SizedBox(height: 10),
                Text(
                  widget.soloFaltantes
                      ? 'Tu teléfono le quitó un permiso a Caudal. Arréglalo aquí:'
                      : 'Caudal te avisará en cuanto un amigo te escriba o le guste tu perfil, aunque la app esté cerrada.',
                  style: const TextStyle(fontSize: 14.5, height: 1.35, color: C.texto2),
                ),
                const SizedBox(height: 14),
                for (var i = 0; i < pasos.length; i++)
                  _Paso(
                    numero: i + 1,
                    paso: pasos[i],
                    hecho: GuiaInstante.hecho(pasos[i], e, inicioHecho: _inicioHecho),
                    fabricante: e.fabricante,
                    alAbrir: () => switch (pasos[i]) {
                      PasoGuia.notificaciones => widget.acciones.pedirNotificaciones(),
                      PasoGuia.bateria => widget.acciones.pedirBateria(),
                      PasoGuia.inicio => widget.acciones.abrirInicio(),
                    },
                    alYaLoHice: pasos[i] == PasoGuia.inicio
                        ? () async {
                            await widget.acciones.marcarInicio(!_inicioHecho);
                            if (mounted) setState(() => _inicioHecho = !_inicioHecho);
                          }
                        : null,
                  ),
                const SizedBox(height: 6),
                const Text('Gasta muy poca batería. Puedes apagarlo cuando quieras en Ajustes › Notificaciones.',
                    style: estiloSecundario),
                const SizedBox(height: 14),
                Row(children: [
                  TextButton(
                    onPressed: () {
                      widget.alAhoraNo?.call();
                      Navigator.of(context).maybePop();
                    },
                    child: const Text('Ahora no'),
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 14),
                      textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                    ),
                    icon: _activando
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.bolt_rounded),
                    label: const Text('Activar'),
                    onPressed: GuiaInstante.listo(e) && !_activando ? _activar : null,
                  ),
                ]),
              ]),
      ),
    );
  }
}

class _Paso extends StatelessWidget {
  const _Paso({
    required this.numero,
    required this.paso,
    required this.hecho,
    required this.fabricante,
    required this.alAbrir,
    this.alYaLoHice,
  });

  final int numero;
  final PasoGuia paso;
  final bool hecho;
  final String fabricante;
  final Future<void> Function() alAbrir;
  final Future<void> Function()? alYaLoHice;

  @override
  Widget build(BuildContext context) {
    final (titulo, ayuda, boton) = switch (paso) {
      PasoGuia.notificaciones => ('Permitir notificaciones', 'Toca «Permitir» cuando el teléfono pregunte.', 'Permitir'),
      PasoGuia.bateria => (
          'Quitar la restricción de batería',
          'Toca «Permitir»: así el teléfono no apaga a Caudal de fondo.',
          'Abrir'
        ),
      PasoGuia.inicio => ('Inicio automático', ayudaInicio(fabricante), 'Abrir'),
    };
    return Container(
      key: ValueKey('paso_${paso.name}'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
      decoration: BoxDecoration(
        color: hecho ? C.exito.withValues(alpha: 0.08) : C.superficie2,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: hecho ? C.exito.withValues(alpha: 0.45) : C.borde),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          child: hecho
              ? const Icon(Icons.check_circle_rounded, key: ValueKey('si'), color: C.exito, size: 26)
              : Container(
                  key: const ValueKey('no'),
                  width: 26,
                  height: 26,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: C.texto3, width: 2)),
                  child: Text('$numero', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: C.texto2)),
                ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(titulo,
                style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: hecho ? C.texto2 : C.texto,
                    decoration: hecho ? TextDecoration.lineThrough : null)),
            const SizedBox(height: 3),
            Text(hecho ? 'Listo' : ayuda, style: estiloSecundario),
            if (paso == PasoGuia.inicio && alYaLoHice != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: InkWell(
                  onTap: alYaLoHice,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text(hecho ? 'Desmarcar' : 'Ya lo hice',
                        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: C.acento)),
                  ),
                ),
              ),
          ]),
        ),
        if (!hecho || paso == PasoGuia.inicio) ...[
          const SizedBox(width: 8),
          OutlinedButton(
            onPressed: alAbrir,
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              visualDensity: VisualDensity.compact,
            ),
            child: Text(boton),
          ),
        ],
      ]),
    );
  }
}

/// Abre la guía como hoja de abajo. [automatica]: la abrió Caudal sola (el «Ahora no» cuenta para no
/// volver a molestar). Devuelve true si la persona activó el modo.
Future<bool> mostrarGuiaInstante(
  BuildContext context, {
  bool soloFaltantes = false,
  bool automatica = false,
  AccionesGuia? acciones,
}) async {
  var activo = false;
  await showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: C.panel,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
    builder: (ctx) => SingleChildScrollView(
      child: GuiaAvisosInstante(
        acciones: acciones ?? AccionesGuia.reales(),
        soloFaltantes: soloFaltantes,
        alAhoraNo: automatica ? () => unawaited(GuiaInstante.ahoraNo()) : null,
        alActivar: () {
          activo = true;
          Navigator.of(ctx).maybePop();
        },
      ),
    ),
  );
  return activo;
}

/// Al abrir Caudal (una vez por sesión, desde el armazón): la guía si el modo está apagado y no se
/// pospuso, o el aviso «pausados» si está encendido y falta algún permiso.
class RevisorGuiaInstante {
  RevisorGuiaInstante._();

  static bool _hecho = false;

  static Future<void> alAbrir({
    required BuildContext? Function() contexto,
    required bool conSesion,
    required void Function(String texto, {String etiqueta, VoidCallback? accion}) avisar,
  }) async {
    if (_hecho || !Novedades.soportado || !conSesion) return;
    _hecho = true;
    if (await GuiaInstante.primeraApertura()) return; // la primera vez, nada encima de lo demás
    await Future<void>.delayed(const Duration(seconds: 8));
    final e = await Novedades.estado();
    if (e == null) return;
    final instante = await AjustesNotificaciones.leer(AjustesNotificaciones.instante.clave);
    final (veces, hasta) = await GuiaInstante.recuerdo();
    final modo = GuiaInstante.queMostrar(
        estado: e, instante: instante, vecesAhoraNo: veces, hasta: hasta, ahora: DateTime.now());
    final ctx = contexto();
    if (modo == null || ctx == null || !ctx.mounted) return;
    if (modo == ModoGuia.pausado) {
      avisar('Tus avisos al instante están pausados', etiqueta: 'Arreglar', accion: () {
        final c = contexto();
        if (c != null && c.mounted) unawaited(mostrarGuiaInstante(c, soloFaltantes: true));
      });
      return;
    }
    // no encima de otra hoja o diálogo
    if (Navigator.of(ctx, rootNavigator: true).canPop()) return;
    final activo = await mostrarGuiaInstante(ctx, automatica: true);
    if (activo) avisar('Listo: te avisaremos al momento');
  }
}
