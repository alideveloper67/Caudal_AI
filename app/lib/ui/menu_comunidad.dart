import 'package:flutter/material.dart';

import '../nucleo/social.dart';
import 'paginas/amigos_pagina.dart';
import 'paginas/directorio_pagina.dart';
import 'paginas/jugar_pagina.dart';
import 'paginas/juntos_pagina.dart';
import 'paginas/mapa_musical_pagina.dart';
import 'paginas/mezclador_pagina.dart';
import 'paginas/moderacion_pagina.dart';
import 'paginas/moderadores_pagina.dart';
import 'paginas/perfil_comun.dart';
import 'paginas/perfil_pagina.dart';
import 'paginas/platos_pagina.dart';
import 'paginas/revision_pagina.dart';
import 'paginas/subir_musica_comunidad.dart';
import 'paginas/subir_musica_pagina.dart';
import 'tema.dart';

/// Una entrada de la comunidad: icono, nombre, qué hay dentro y la pantalla que abre.
class EntradaComunidad {
  const EntradaComunidad(this.icono, this.titulo, this.detalle, this.crear);
  final IconData icono;
  final String titulo;
  final String detalle;
  final WidgetBuilder crear;
}

/// Un solo sitio desde donde se llega a todo lo de la comunidad, ordenado en tres grupos:
/// tu gente, la música de la gente y lo de jugar y mezclar. La barra lateral de pantallas anchas usa
/// las mismas entradas, para que nombres y descripciones coincidan en todas partes.
class MenuComunidad {
  MenuComunidad._();

  static final perfil = EntradaComunidad(Icons.account_circle_rounded, 'Mi perfil',
      'Tu foto, tu descripción y tu canción favorita', (_) => const PerfilPagina());
  static final amigos = EntradaComunidad(Icons.group_rounded, 'Amigos',
      'Busca por usuario, solicitudes, seguidores y seguidos', (_) => const AmigosPagina());
  static final directorio = EntradaComunidad(Icons.explore_rounded, 'Perfiles de Caudal',
      'Descubre gente, da me gusta y agrégala', (_) => const DirectorioPagina());
  static final juntos = EntradaComunidad(Icons.groups_2_rounded, 'Escuchar juntos',
      'La misma canción a la vez con tus amigos', (_) => const JuntosPagina());
  static final musica = EntradaComunidad(Icons.library_music_rounded, 'Música de la comunidad',
      'Lo que sube la gente, con su carátula', (_) => const ComunidadPagina());
  static final subir = EntradaComunidad(Icons.cloud_upload_rounded, 'Subir mi música',
      'Comparte tus canciones con la comunidad', (_) => const SubirMusicaPagina());
  static final mapa = EntradaComunidad(Icons.travel_explore_rounded, 'Mapa musical',
      'Lo que más suena esta semana en tu ciudad y tu país', (_) => const MapaMusicalPagina());
  static final jugar = EntradaComunidad(Icons.sports_esports_rounded, 'Jugar',
      'Adivina la canción, duelos y retos de escucha', (_) => const JugarPagina());
  static final mezclador = EntradaComunidad(Icons.album_rounded, 'Mezclador',
      'Un DJ automático y tu propia mesa', (_) => const MezcladorPagina());
  static final platos = EntradaComunidad(Icons.album_outlined, 'Platos',
      'Mezcla a mano con dos platos y graba tu set', (_) => const PlatosPagina());

  /// Los grupos de la hoja, en orden.
  static final secciones = <(String, List<EntradaComunidad>)>[
    // «Amigos» no va aquí: se entra desde Mensajes (y la barra lateral de pantallas anchas)
    ('Tu gente', [perfil, directorio, juntos]),
    ('Música de la gente', [musica, subir, mapa]),
    ('Juega y mezcla', [jugar, mezclador, platos]),
  ];

  static Future<void> abrir(BuildContext context) {
    final navegador = Navigator.of(context);
    return showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: C.panel,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (hoja) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.72,
        minChildSize: 0.4,
        maxChildSize: 0.94,
        builder: (_, scroll) => ListView(
          controller: scroll,
          padding: EdgeInsets.fromLTRB(16, 0, 16, 20 + MediaQuery.viewPaddingOf(hoja).bottom),
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(6, 0, 6, 2),
              child: Text('Comunidad', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(6, 0, 6, 4),
              child: Text('Tu gente, su música y lo que pueden hacer juntos.',
                  style: TextStyle(fontSize: 13.5, color: C.texto2)),
            ),
            for (final (titulo, entradas) in secciones)
              GrupoMenu(
                titulo: titulo,
                filas: [
                  for (final e in entradas)
                    FilaMenu(
                      icono: e.icono,
                      titulo: e.titulo,
                      detalle: e.detalle,
                      alTocar: () {
                        Navigator.of(hoja).pop();
                        navegador.push(MaterialPageRoute(builder: e.crear));
                      },
                    ),
                ],
              ),
            _EntradasModeracion(contexto: context, hoja: hoja, navegador: navegador),
          ],
        ),
      ),
    );
  }
}

/// Un grupo de la hoja: su título chiquito y las filas juntas en una sola caja, separadas por una
/// línea fina (como los menús de ajustes del teléfono).
class GrupoMenu extends StatelessWidget {
  const GrupoMenu({super.key, required this.titulo, required this.filas});
  final String titulo;
  final List<Widget> filas;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 16, 8, 8),
            child: Semantics(
              header: true,
              child: Text(titulo,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: C.texto2, letterSpacing: 0.2)),
            ),
          ),
          Material(
            color: C.superficie,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final (i, f) in filas.indexed) ...[
                if (i > 0) Divider(height: 1, thickness: 0.6, indent: 66, color: C.texto3.withValues(alpha: 0.18)),
                f,
              ],
            ]),
          ),
        ],
      );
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
    return GrupoMenu(titulo: 'Moderación', filas: [
      FilaMenu(
        icono: Icons.shield_rounded,
        tono: dorado,
        titulo: 'Moderación',
        detalle: m.dueno ? 'Eres dueño de Caudal: puedes moderar todo' : 'Puedes moderar: ${nombres.join(', ')}',
        alTocar: () => _abrir((_) => ModeracionPagina(inicial: m)),
      ),
      if (m.tiene(ModuloModeracion.revision))
        FilaMenu(
          icono: Icons.fact_check_rounded,
          tono: dorado,
          titulo: 'Revisión de música',
          detalle: 'Aprueba o rechaza lo que suben',
          contador: _pendientes,
          etiquetaContador: '$_pendientes por revisar',
          alTocar: () => _abrir((_) => const RevisionPagina()),
        ),
      if (m.dueno)
        FilaMenu(
          icono: Icons.admin_panel_settings_rounded,
          tono: dorado,
          titulo: 'Moderadores',
          detalle: 'Elige quién modera y en qué',
          alTocar: () => _abrir((_) => const ModeradoresPagina()),
        ),
    ]);
  }
}

/// Una fila de [GrupoMenu]: icono en su cuadradito de color, nombre, qué hay dentro y una flecha
/// (o el número de pendientes).
class FilaMenu extends StatelessWidget {
  const FilaMenu({
    super.key,
    required this.icono,
    required this.titulo,
    required this.detalle,
    required this.alTocar,
    this.tono,
    this.contador = 0,
    this.etiquetaContador = '',
  });
  final IconData icono;
  final Color? tono;
  final String titulo;
  final String detalle;
  final VoidCallback alTocar;
  final int contador;
  final String etiquetaContador;

  @override
  Widget build(BuildContext context) {
    final color = tono ?? C.acento;
    return InkWell(
      onTap: alTocar,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 60),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(children: [
            Container(
              width: 38, height: 38,
              decoration: BoxDecoration(color: color.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(11)),
              child: Icon(icono, color: color, size: 21),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(titulo, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(detalle, style: const TextStyle(fontSize: 12.5, color: C.texto2, height: 1.25)),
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
    );
  }
}
