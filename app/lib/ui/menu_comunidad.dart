import 'package:flutter/material.dart';

import '../nucleo/social.dart';
import 'paginas/amigos_pagina.dart';
import 'paginas/directorio_pagina.dart';
import 'paginas/emisora_pagina.dart';
import 'paginas/jugar_pagina.dart';
import 'paginas/mapa_musical_pagina.dart';
import 'paginas/mezclador_pagina.dart';
import 'paginas/moderacion_pagina.dart';
import 'paginas/moderadores_pagina.dart';
import 'paginas/perfil_comun.dart';
import 'paginas/perfil_pagina.dart';
import 'paginas/platos_pagina.dart';
import 'paginas/reto_dj_pagina.dart';
import 'paginas/revision_pagina.dart';
import 'paginas/subir_musica_comunidad.dart';
import 'paginas/subir_musica_pagina.dart';
import 'tema.dart';

/// Un solo sitio desde donde se llega a todo lo de la comunidad: tu perfil, la gente,
/// los amigos, la música que sube la gente y el mezclador.
class MenuComunidad {
  MenuComunidad._();

  static final _opciones = <_Opcion>[
    _Opcion(Icons.account_circle_rounded, 'Mi perfil', 'Tu foto, tu descripción y tu canción favorita',
        (_) => const PerfilPagina()),
    _Opcion(Icons.explore_rounded, 'Perfiles de Caudal', 'Descubre gente, da me gusta y agrégala',
        (_) => const DirectorioPagina()),
    _Opcion(Icons.group_add_rounded, 'Amigos y solicitudes', 'Quién quiere ser tu amigo y a quién escribirle',
        (_) => const AmigosPagina()),
    _Opcion(Icons.library_music_rounded, 'Música de la comunidad', 'Lo que sube la gente, con su carátula',
        (_) => const ComunidadPagina()),
    _Opcion(Icons.cloud_upload_rounded, 'Subir mi música', 'Comparte tus canciones con la comunidad',
        (_) => const SubirMusicaPagina()),
    _Opcion(Icons.album_rounded, 'Mezclador', 'Un DJ automático y tu propia mesa',
        (_) => const MezcladorPagina()),
    _Opcion(Icons.album_outlined, 'Platos', 'Mezcla a mano con dos platos y graba tu set',
        (_) => const PlatosPagina()),
    _Opcion(Icons.emoji_events_rounded, 'Reto de DJ', '5 canciones por semana: mezcla, vota y gana insignias',
        (_) => const RetoDjPagina()),
    _Opcion(Icons.sports_esports_rounded, 'Jugar', 'Adivina la canción, duelos de canciones y retos de escucha',
        (_) => const JugarPagina()),
    _Opcion(Icons.travel_explore_rounded, 'Mapa musical', 'Lo que más suena esta semana en tu ciudad y tu país',
        (_) => const MapaMusicalPagina()),
    _Opcion(Icons.sensors_rounded, 'En vivo', 'Emisoras en vivo de tus amigos y la gente que sigues; ponte en vivo tú',
        (_) => const EmisorasPagina()),
  ];

  /// Abre una de las pantallas por su posición (0 = Mi perfil ... 5 = Mezclador, 6 = Platos).
  static Widget pantalla(int i, BuildContext context) => _opciones[i].crear(context);

  static Future<void> abrir(BuildContext context) {
    final navegador = Navigator.of(context);
    return showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: C.panel,
      builder: (hoja) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(6, 0, 6, 4),
              child: Text('Comunidad', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(6, 0, 6, 12),
              child: Text('Tu perfil, la gente de Caudal y su música.', style: TextStyle(fontSize: 13.5, color: C.texto2)),
            ),
            for (final o in _opciones)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Material(
                  color: C.superficie,
                  borderRadius: BorderRadius.circular(16),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () {
                      Navigator.of(hoja).pop();
                      navegador.push(MaterialPageRoute(builder: o.crear));
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      child: Row(children: [
                        Container(
                          width: 42, height: 42,
                          decoration: BoxDecoration(color: C.acento.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(12)),
                          child: Icon(o.icono, color: C.acento),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(o.titulo, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
                            const SizedBox(height: 2),
                            Text(o.detalle, style: const TextStyle(fontSize: 12.5, color: C.texto2)),
                          ]),
                        ),
                        const Icon(Icons.chevron_right_rounded, color: C.texto3),
                      ]),
                    ),
                  ),
                ),
              ),
            _EntradasModeracion(contexto: context, hoja: hoja, navegador: navegador),
          ]),
        ),
      ),
    );
  }
}

/// Lo de la moderación, solo para quien tiene algún módulo: «Moderación» (qué puede moderar),
/// «Revisión de música» con cuántas esperan (módulo revision) y, para los dueños, «Moderadores».
class _EntradasModeracion extends StatefulWidget {
  const _EntradasModeracion({required this.contexto, required this.hoja, required this.navegador});
  final BuildContext contexto;
  final BuildContext hoja;
  final NavigatorState navegador;

  @override
  State<_EntradasModeracion> createState() => _EntradasModeracionState();
}

class _EntradasModeracionState extends State<_EntradasModeracion> {
  MiModeracion _mia = MiModeracion.nada;
  int _pendientes = 0;

  @override
  void initState() {
    super.initState();
    _mirar();
  }

  Future<void> _mirar() async {
    try {
      final social = socialDe(widget.contexto);
      if (social == null) return;
      final m = await social.miModeracion();
      if (!m.modera) return;
      final n = m.tiene(ModuloModeracion.revision) ? await social.revisionContar() : 0;
      if (mounted) {
        setState(() {
          _mia = m;
          _pendientes = n;
        });
      }
    } catch (_) {}
  }

  void _abrir(WidgetBuilder b) {
    Navigator.of(widget.hoja).pop();
    widget.navegador.push(MaterialPageRoute<void>(builder: b));
  }

  @override
  Widget build(BuildContext context) {
    final m = _mia;
    if (!m.modera) return const SizedBox.shrink();
    const dorado = Color(0xFFF5C451);
    final nombres = [for (final x in ModuloModeracion.todos) if (m.tiene(x.clave)) x.nombre];
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _FilaMenu(
        icono: Icons.shield_rounded,
        tono: dorado,
        titulo: 'Moderación',
        detalle: m.dueno ? 'Eres dueño de Caudal: puedes moderar todo' : 'Puedes moderar: ${nombres.join(', ')}',
        alTocar: () => _abrir((_) => ModeracionPagina(inicial: m)),
      ),
      if (m.tiene(ModuloModeracion.revision))
        _FilaMenu(
          icono: Icons.fact_check_rounded,
          tono: dorado,
          titulo: 'Revisión de música',
          detalle: 'Aprueba o rechaza lo que suben',
          contador: _pendientes,
          etiquetaContador: '$_pendientes por revisar',
          alTocar: () => _abrir((_) => const RevisionPagina()),
        ),
      if (m.dueno)
        _FilaMenu(
          icono: Icons.admin_panel_settings_rounded,
          tono: dorado,
          titulo: 'Moderadores',
          detalle: 'Elige quién modera y en qué',
          alTocar: () => _abrir((_) => const ModeradoresPagina()),
        ),
    ]);
  }
}

class _FilaMenu extends StatelessWidget {
  const _FilaMenu({
    required this.icono,
    required this.tono,
    required this.titulo,
    required this.detalle,
    required this.alTocar,
    this.contador = 0,
    this.etiquetaContador = '',
  });
  final IconData icono;
  final Color tono;
  final String titulo;
  final String detalle;
  final VoidCallback alTocar;
  final int contador;
  final String etiquetaContador;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Material(
        color: C.superficie,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: alTocar,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(children: [
              Container(
                width: 42, height: 42,
                decoration: BoxDecoration(color: tono.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(12)),
                child: Icon(icono, color: tono),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(titulo, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 2),
                  Text(detalle, style: const TextStyle(fontSize: 12.5, color: C.texto2)),
                ]),
              ),
              if (contador > 0)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                  decoration: BoxDecoration(color: C.acento, borderRadius: BorderRadius.circular(10)),
                  child: Text('$contador',
                      semanticsLabel: etiquetaContador,
                      style: TextStyle(color: C.acentoTexto, fontSize: 12, fontWeight: FontWeight.w900)),
                )
              else
                const Icon(Icons.chevron_right_rounded, color: C.texto3),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Opcion {
  const _Opcion(this.icono, this.titulo, this.detalle, this.crear);
  final IconData icono;
  final String titulo;
  final String detalle;
  final WidgetBuilder crear;
}
