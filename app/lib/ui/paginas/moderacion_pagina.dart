import 'package:flutter/material.dart';

import '../../nucleo/nube.dart';
import '../../nucleo/social.dart';
import '../comunes.dart';
import '../tema.dart';
import 'grupos_pagina.dart';
import 'mascota_pagina.dart';
import 'moderadores_pagina.dart';
import 'perfil_comun.dart';
import 'reportes_moderacion_pagina.dart';
import 'revision_pagina.dart';

/// «Moderación»: qué módulos tiene esta cuenta, qué puede hacer con cada uno y atajos a sus pantallas.
/// Los dueños de Caudal ven además el panel «Moderadores».
class ModeracionPagina extends StatefulWidget {
  const ModeracionPagina({super.key, this.social, this.inicial});

  /// Para las pruebas (en la app se usa la sesión de la cuenta).
  final Social? social;

  /// Lo que ya se sabía al abrirla (el menú lo acaba de preguntar): se muestra sin esperar.
  final MiModeracion? inicial;

  @override
  State<ModeracionPagina> createState() => _ModeracionPaginaState();
}

class _ModeracionPaginaState extends State<ModeracionPagina> {
  Social? _social;
  MiModeracion? _mia;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _mia = widget.inicial;
    if (widget.social != null) {
      _social = widget.social;
      _cargar();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _social = socialDe(context);
        _cargar();
      });
    }
  }

  Future<void> _cargar() async {
    final social = _social;
    if (social == null) {
      setState(() => _error = const SinConexion());
      return;
    }
    try {
      final m = await social.miModeracion();
      if (mounted) {
        setState(() {
          _mia = m;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// La pantalla propia de cada módulo (si la tiene en la app).
  (String, WidgetBuilder)? _atajo(String clave) => switch (clave) {
        ModuloModeracion.revision => ('Abrir Revisión de música', (_) => const RevisionPagina()),
        ModuloModeracion.grupos => ('Ver grupos', (_) => const ExplorarGruposPagina()),
        ModuloModeracion.mascotas => ('Abrir Mascotita', (_) => const MascotaPagina()),
        _ => null,
      };

  void _ir(WidgetBuilder b) => Navigator.of(context).push(MaterialPageRoute<void>(builder: b));

  @override
  Widget build(BuildContext context) {
    final m = _mia;
    return Scaffold(
      appBar: AppBar(title: const Text('Moderación', style: estiloTituloBarra)),
      body: _error != null && m == null
          ? errorAmable(_error!, _cargar)
          : m == null
              ? const Center(child: CircularProgressIndicator())
              // (quien solo tenía módulos retirados, como el Reto de DJ, ya no tiene nada que moderar)
              : !(m.dueno || ModuloModeracion.vigentes.any((x) => m.tiene(x.clave)))
                  ? const Vacio(
                      icono: Icons.shield_outlined,
                      titulo: 'No tienes nada que moderar',
                      texto: 'Los dueños de Caudal eligen quién ayuda a moderar y en qué. Si te encargan algo, aparecerá aquí.',
                    )
                  : RefreshIndicator(
                      onRefresh: _cargar,
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.s, Esp.lado, 80),
                        children: [
                          Text(
                            m.dueno
                                ? 'Eres dueño de Caudal: tienes todos los módulos y decides quién más modera.'
                                : 'Esto es lo que los dueños de Caudal te encargaron moderar.',
                            style: estiloSecundario,
                          ),
                          const SizedBox(height: Esp.m),
                          if (m.dueno) ...[
                            _Tarjeta(
                              icono: Icons.admin_panel_settings_rounded,
                              titulo: 'Moderadores',
                              texto: 'Nombra moderador a cualquier cuenta y elige qué módulos le das, o quítaselos.',
                              boton: 'Abrir Moderadores',
                              alPulsar: () => _ir((_) => const ModeradoresPagina()),
                              dorado: true,
                            ),
                          ],
                          for (final x in ModuloModeracion.vigentes)
                            if (m.tiene(x.clave))
                              _Tarjeta(
                                icono: iconoModulo(x.clave),
                                titulo: x.nombre,
                                texto: x.queHace,
                                boton: _atajo(x.clave)?.$1,
                                alPulsar: _atajo(x.clave) == null ? null : () => _ir(_atajo(x.clave)!.$2),
                              ),
                          // lo reportado que espera revisión
                          if (m.tiene(ModuloModeracion.revision))
                            _Tarjeta(
                              icono: Icons.auto_stories_rounded,
                              titulo: ReportesModeracionPagina.titulo(TipoReportes.destacadas),
                              texto: 'Las historias destacadas que la gente reportó. Con 3 reportes se ocultan solas '
                                  'hasta que decidas si se quedan o se quitan.',
                              boton: 'Revisar historias',
                              alPulsar: () => _ir((_) => const ReportesModeracionPagina(tipo: TipoReportes.destacadas)),
                            ),
                          if (m.dueno)
                            _Tarjeta(
                              icono: Icons.wallpaper_rounded,
                              titulo: ReportesModeracionPagina.titulo(TipoReportes.fondos),
                              texto: 'Los fondos propios (GIF) de donadores que la gente reportó. Con 3 reportes se '
                                  'ocultan solos hasta que decidas. Solo los dueños de Caudal los revisan.',
                              boton: 'Revisar fondos',
                              alPulsar: () => _ir((_) => const ReportesModeracionPagina(tipo: TipoReportes.fondos)),
                              dorado: true,
                            ),
                          if (!m.dueno && ModuloModeracion.vigentes.any((x) => !m.tiene(x.clave))) ...[
                            const SizedBox(height: Esp.s),
                            Text(
                              'No tienes: ${[
                                for (final x in ModuloModeracion.vigentes)
                                  if (!m.tiene(x.clave)) x.nombre
                              ].join(', ')}. Si necesitas alguno, pídeselo a un dueño de Caudal.',
                              style: estiloDetalle,
                            ),
                          ],
                        ],
                      ),
                    ),
    );
  }
}

class _Tarjeta extends StatelessWidget {
  const _Tarjeta({required this.icono, required this.titulo, required this.texto, this.boton, this.alPulsar, this.dorado = false});
  final IconData icono;
  final String titulo;
  final String texto;
  final String? boton;
  final VoidCallback? alPulsar;
  final bool dorado;

  @override
  Widget build(BuildContext context) {
    final tono = dorado ? const Color(0xFFF5C451) : C.acento;
    return Container(
      margin: const EdgeInsets.only(bottom: Esp.m),
      padding: const EdgeInsets.all(Esp.l),
      decoration: BoxDecoration(
        color: C.superficie,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: dorado ? tono.withValues(alpha: 0.4) : C.borde),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 40, height: 40,
            decoration: BoxDecoration(color: tono.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(12)),
            child: Icon(icono, color: tono),
          ),
          const SizedBox(width: Esp.m),
          Expanded(child: Text(titulo, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800))),
        ]),
        const SizedBox(height: Esp.s),
        Text(texto, style: estiloSecundario),
        if (boton != null && alPulsar != null) ...[
          const SizedBox(height: Esp.m),
          OutlinedButton.icon(
            onPressed: alPulsar,
            icon: const Icon(Icons.arrow_forward_rounded, size: 18),
            label: Text(boton!),
            style: OutlinedButton.styleFrom(foregroundColor: tono, shape: const StadiumBorder()),
          ),
        ],
      ]),
    );
  }
}
