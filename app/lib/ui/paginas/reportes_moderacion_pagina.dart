// Las revisiones de lo que la gente reporta (nucleo/moderacion_reportes.dart):
//
//   · «Fondos de perfil reportados»: el GIF propio de un donador. Solo los dueños de Caudal.
//   · «Historias destacadas reportadas»: quien tiene el módulo «Revisión de música» (y los dueños).
//
// Cada reporte enseña lo reportado tal cual se ve, cuántas personas lo reportaron y lo que escribieron,
// y dos decisiones con confirmación: Mantener o Quitar. Al decidir, sale de la lista.

import 'package:flutter/material.dart';

import '../../nucleo/moderacion_reportes.dart';
import '../../nucleo/nube.dart';
import '../../nucleo/social.dart';
import '../comunes.dart';
import '../premium/fondos_animados.dart';
import '../tema.dart';
import 'historias_ui.dart' show LienzoHistoria;
import 'perfil_comun.dart';

/// Qué se revisa.
enum TipoReportes { fondos, destacadas }

class ReportesModeracionPagina extends StatefulWidget {
  const ReportesModeracionPagina({super.key, required this.tipo, this.api});
  final TipoReportes tipo;

  /// Para las pruebas (en la app se usa la sesión de la cuenta).
  final ReportesApi? api;

  static String titulo(TipoReportes t) =>
      t == TipoReportes.fondos ? 'Fondos de perfil reportados' : 'Historias destacadas reportadas';

  @override
  State<ReportesModeracionPagina> createState() => _ReportesModeracionPaginaState();
}

class _ReportesModeracionPaginaState extends State<ReportesModeracionPagina> {
  ReportesApi? _api;
  List<FondoReportado>? _fondos;
  List<DestacadaReportada>? _destacadas;
  Object? _error;

  /// Lo que se está decidiendo ahora (usuario del fondo o id de la destacada): sus botones esperan.
  final _ocupados = <Object>{};

  bool get _sonFondos => widget.tipo == TipoReportes.fondos;

  @override
  void initState() {
    super.initState();
    if (widget.api != null) {
      _api = widget.api;
      _cargar();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final s = socialDe(context);
        _api = s == null ? null : ReportesApi.de(s.sesion);
        _cargar();
      });
    }
  }

  Future<void> _cargar() async {
    final api = _api;
    if (api == null) {
      setState(() => _error = const SinConexion());
      return;
    }
    try {
      final fondos = _sonFondos ? await api.fondos() : null;
      final destacadas = _sonFondos ? null : await api.destacadas();
      if (!mounted) return;
      setState(() {
        _fondos = fondos ?? _fondos;
        _destacadas = destacadas ?? _destacadas;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _aviso(String t) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t)));

  /// Pregunta, decide en el servidor y, si salió bien, lo quita de la lista.
  Future<void> _decidir({
    required Object clave,
    required String titulo,
    required String texto,
    required String si,
    required Future<void> Function() hacer,
    required String hecho,
  }) async {
    if (!await confirmar(context, titulo, texto, si: si) || !mounted) return;
    setState(() => _ocupados.add(clave));
    try {
      await hacer();
      if (!mounted) return;
      setState(() {
        _fondos?.removeWhere((f) => f.usuario == clave);
        _destacadas?.removeWhere((d) => d.id == clave);
      });
      _aviso(hecho);
    } catch (e) {
      if (mounted) _aviso(Social.error(e));
    } finally {
      if (mounted) setState(() => _ocupados.remove(clave));
    }
  }

  void _mantenerFondo(FondoReportado f) => _decidir(
        clave: f.usuario,
        titulo: 'Mantener el fondo de @${f.usuario}',
        texto: 'Se borran sus reportes y vuelve a verse en su perfil. Este mismo fondo ya no se podrá volver a reportar.',
        si: 'Mantener',
        hacer: () => _api!.revisarFondo(f.usuario, mantener: true),
        hecho: 'Listo: el fondo de @${f.usuario} se queda.',
      );

  void _quitarFondo(FondoReportado f) => _decidir(
        clave: f.usuario,
        titulo: 'Quitar el fondo de @${f.usuario}',
        texto: 'Su perfil se queda sin fondo propio y se borran los reportes. Podrá subir otro si quiere.',
        si: 'Quitar',
        hacer: () => _api!.revisarFondo(f.usuario, mantener: false),
        hecho: 'Listo: quitamos el fondo de @${f.usuario}.',
      );

  void _mantenerDestacada(DestacadaReportada d) => _decidir(
        clave: d.id,
        titulo: 'Mantener esta historia',
        texto: 'Vuelve a verse en el perfil de @${d.usuario} y los reportes ya no la ocultarán.',
        si: 'Mantener',
        hacer: () => _api!.moderarDestacada(d.id, mantener: true),
        hecho: 'Listo: la historia de @${d.usuario} se queda.',
      );

  void _quitarDestacada(DestacadaReportada d) => _decidir(
        clave: d.id,
        titulo: 'Quitar esta historia',
        texto: 'Deja de verse para todos. @${d.usuario} verá que se la retiraron.',
        si: 'Quitar',
        hacer: () => _api!.moderarDestacada(d.id, mantener: false),
        hecho: 'Listo: quitamos la historia de @${d.usuario}.',
      );

  @override
  Widget build(BuildContext context) {
    final cargado = _sonFondos ? _fondos != null : _destacadas != null;
    final vacio = _sonFondos ? (_fondos?.isEmpty ?? true) : (_destacadas?.isEmpty ?? true);
    return Scaffold(
      appBar: AppBar(title: Text(ReportesModeracionPagina.titulo(widget.tipo), style: estiloTituloBarra)),
      body: _error != null && !cargado
          ? errorAmable(_error!, _cargar)
          : !cargado
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _cargar,
                  child: vacio
                      ? ListView(children: [
                          const SizedBox(height: 80),
                          Vacio(
                            icono: Icons.verified_user_outlined,
                            titulo: 'Nada que revisar',
                            texto: _sonFondos
                                ? 'Cuando alguien reporte el fondo de un perfil, aparecerá aquí.'
                                : 'Cuando alguien reporte una historia destacada, aparecerá aquí.',
                          ),
                        ])
                      : ListView(
                          padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.s, Esp.lado, 80),
                          children: [
                            Text(
                              'Con $reportesParaOcultar reportes de personas distintas se ocultan solas hasta que '
                              'decidas. Lo que mantengas vuelve a verse; lo que quites deja de verse para todos.',
                              style: estiloSecundario,
                            ),
                            const SizedBox(height: Esp.m),
                            if (_sonFondos)
                              for (final f in _fondos!)
                                _Reporte(
                                  key: ValueKey('fondo_${f.usuario}'),
                                  usuario: f.usuario,
                                  reportes: f.reportes,
                                  oculto: f.oculto,
                                  motivos: f.motivos,
                                  ocupado: _ocupados.contains(f.usuario),
                                  vista: _VistaFondo(f),
                                  alMantener: () => _mantenerFondo(f),
                                  alQuitar: () => _quitarFondo(f),
                                )
                            else
                              for (final d in _destacadas!)
                                _Reporte(
                                  key: ValueKey('destacada_${d.id}'),
                                  usuario: d.usuario,
                                  reportes: d.reportes,
                                  oculto: d.retirada,
                                  motivos: d.motivos,
                                  ocupado: _ocupados.contains(d.id),
                                  vista: _VistaHistoria(d),
                                  alMantener: () => _mantenerDestacada(d),
                                  alQuitar: () => _quitarDestacada(d),
                                ),
                          ],
                        ),
                ),
    );
  }
}

/// Una fila: la vista previa a la izquierda; quién, cuántos reportes, qué escribieron y las dos decisiones.
class _Reporte extends StatelessWidget {
  const _Reporte({
    super.key,
    required this.usuario,
    required this.reportes,
    required this.oculto,
    required this.motivos,
    required this.ocupado,
    required this.vista,
    required this.alMantener,
    required this.alQuitar,
  });

  final String usuario;
  final int reportes;
  final bool oculto;
  final List<String> motivos;
  final bool ocupado;
  final Widget vista;
  final VoidCallback alMantener;
  final VoidCallback alQuitar;

  static const _maxMotivos = 3;

  @override
  Widget build(BuildContext context) {
    final quienes = reportes == 1 ? 'Lo reportó 1 persona' : 'Lo reportaron $reportes personas';
    return Container(
      margin: const EdgeInsets.only(bottom: Esp.m),
      padding: const EdgeInsets.all(Esp.m),
      decoration: BoxDecoration(
        color: C.superficie,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: C.borde),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        vista,
        const SizedBox(width: Esp.m),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('@$usuario', maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            const SizedBox(height: 2),
            Text(quienes, style: estiloSecundario),
            const SizedBox(height: 6),
            _Estado(oculto: oculto),
            if (motivos.isNotEmpty) ...[
              const SizedBox(height: Esp.s),
              for (final m in motivos.take(_maxMotivos))
                Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Text('“$m”', maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, fontStyle: FontStyle.italic, color: C.texto2)),
                ),
              if (motivos.length > _maxMotivos)
                Text('y ${motivos.length - _maxMotivos} motivos más', style: estiloDetalle),
            ] else ...[
              const SizedBox(height: Esp.s),
              const Text('No escribieron un motivo.', style: estiloDetalle),
            ],
            const SizedBox(height: Esp.m),
            Wrap(spacing: Esp.s, runSpacing: Esp.s, children: [
              OutlinedButton.icon(
                onPressed: ocupado ? null : alMantener,
                icon: const Icon(Icons.check_rounded, size: 18),
                label: const Text('Mantener'),
                style: OutlinedButton.styleFrom(shape: const StadiumBorder()),
              ),
              FilledButton.icon(
                onPressed: ocupado ? null : alQuitar,
                icon: ocupado
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.block_rounded, size: 18),
                label: const Text('Quitar'),
                style: FilledButton.styleFrom(shape: const StadiumBorder(), backgroundColor: C.error, foregroundColor: Colors.white),
              ),
            ]),
          ]),
        ),
      ]),
    );
  }
}

class _Estado extends StatelessWidget {
  const _Estado({required this.oculto});
  final bool oculto;

  @override
  Widget build(BuildContext context) {
    final color = oculto ? const Color(0xFFF5A524) : C.texto3;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(10)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(oculto ? Icons.visibility_off_rounded : Icons.visibility_rounded, size: 13, color: color),
        const SizedBox(width: 4),
        Flexible(
          child: Text(oculto ? 'Oculto hasta que decidas' : 'Todavía se ve',
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: color)),
        ),
      ]),
    );
  }
}

/// El marco de la vista previa (9:16, como se ve en el teléfono). Al tocarla se abre en grande.
class _Marco extends StatelessWidget {
  const _Marco({required this.etiqueta, required this.pequena, required this.grande});
  final String etiqueta;
  final Widget pequena;
  final Widget Function() grande;

  static const ancho = 96.0;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: '$etiqueta. Toca para verla en grande',
        excludeSemantics: true,
        child: GestureDetector(
          onTap: () => showDialog<void>(
            context: context,
            builder: (c) => Dialog(
              backgroundColor: Colors.transparent,
              insetPadding: const EdgeInsets.all(24),
              child: GestureDetector(
                onTap: () => Navigator.of(c).pop(),
                child: AspectRatio(
                  aspectRatio: 9 / 16,
                  child: ClipRRect(borderRadius: BorderRadius.circular(22), child: grande()),
                ),
              ),
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: SizedBox(width: ancho, height: ancho * 16 / 9, child: pequena),
          ),
        ),
      );
}

class _VistaFondo extends StatelessWidget {
  const _VistaFondo(this.f);
  final FondoReportado f;

  @override
  Widget build(BuildContext context) {
    final fondo = f.fondo;
    if (fondo == null) {
      return Container(
        width: _Marco.ancho,
        height: _Marco.ancho * 16 / 9,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(color: C.superficie2, borderRadius: BorderRadius.circular(14)),
        child: const Text('Ya no tiene fondo propio', textAlign: TextAlign.center, style: estiloDetalle),
      );
    }
    Widget gif({required bool animar}) => FondoAnimado(clave: fondo.fondo, color: C.acento, url: fondo.urlCompleta, animar: animar);
    return _Marco(etiqueta: 'Fondo de @${f.usuario}', pequena: gif(animar: true), grande: () => gif(animar: true));
  }
}

class _VistaHistoria extends StatelessWidget {
  const _VistaHistoria(this.d);
  final DestacadaReportada d;

  @override
  Widget build(BuildContext context) => _Marco(
        etiqueta: 'Historia de @${d.usuario}',
        pequena: LienzoHistoria(historia: d.historia, ms: 2500, animar: false, ligero: true),
        grande: () => LienzoHistoria(historia: d.historia, ms: 2500, animar: false),
      );
}
