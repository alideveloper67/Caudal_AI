import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../nucleo/mezcla_dj.dart' show PerfilMezcla;
import '../nucleo/seleccion.dart';
import 'seleccion_orden.dart';
import 'servicios.dart';
import 'tema.dart';

/// La barra del modo selección: cuántas canciones hay marcadas y qué hacer con ellas
/// (reproducir, descargar, guardar en una lista, remix con el DJ, cola, me gusta y lo propio de
/// cada pantalla). Se pone sobre el mini reproductor, en el armazón, y sale sola al terminar.
class BarraSeleccion extends StatelessWidget {
  const BarraSeleccion({super.key});

  @override
  Widget build(BuildContext context) {
    final s = Caudal.of(context);
    return ListenableBuilder(
      listenable: s.seleccion,
      builder: (context, _) {
        final sel = s.seleccion;
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          transitionBuilder: (hijo, anim) => SlideTransition(
            position: Tween(begin: const Offset(0, 0.4), end: Offset.zero).animate(anim),
            child: FadeTransition(opacity: anim, child: hijo),
          ),
          child: sel.activa
              ? _Cuerpo(key: const ValueKey('barra_seleccion'), s: s)
              : const SizedBox.shrink(key: ValueKey('sin_seleccion')),
        );
      },
    );
  }
}

class _Cuerpo extends StatelessWidget {
  const _Cuerpo({super.key, required this.s});
  final Servicios s;

  Future<void> _terminar(Future<bool> Function() accion) async {
    if (await accion()) s.seleccion.salir();
  }

  @override
  Widget build(BuildContext context) {
    final sel = s.seleccion;
    final n = sel.cuenta;
    final extras = sel.lista?.extras ?? const <AccionSel>[];
    final hayTodas = (sel.lista?.visibles().isNotEmpty ?? false);

    Future<void> mezclar() async {
      final r = await showModalBottomSheet<_Remix>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        builder: (ctx) => _HojaRemix(cuenta: n),
      );
      if (r == null) return;
      if (s.mezclarSeleccion(sel.elegidas, perfil: r.perfil)) sel.salir();
    }

    return Material(
      color: C.superficie3,
      elevation: 12,
      child: SafeArea(
        top: false,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 8, 0),
            child: Row(children: [
              IconButton(
                tooltip: 'Terminar la selección',
                icon: const Icon(Icons.close_rounded),
                onPressed: sel.salir,
              ),
              Expanded(
                child: Text('$n ${n == 1 ? 'seleccionada' : 'seleccionadas'}',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              ),
              if (hayTodas)
                TextButton(
                  onPressed: sel.todas,
                  child: Text(sel.estanTodas ? 'Ninguna' : 'Todas'),
                ),
            ]),
          ),
          SizedBox(
            height: 68,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              children: [
                if (!kIsWeb)
                  _Accion(Icons.download_rounded, 'Descargar',
                      () => _terminar(() => s.descargarSeleccion(context, sel.elegidas))),
                _Accion(Icons.playlist_add_rounded, 'A una lista',
                    () => _terminar(() => s.anadirALista(context, sel.elegidas))),
                _Accion(Icons.graphic_eq_rounded, 'Remix DJ', mezclar),
                // lo propio de la pantalla (quitar de la lista, borrar...) queda a la vista, no al final
                for (final e in extras)
                  _Accion(e.icono, e.etiqueta, () => _terminar(() => e.hacer(context, sel.elegidas)),
                      peligro: e.peligro),
                if (sel.lista?.reordenar != null)
                  _Accion(Icons.sort_rounded, 'Ordenar', () => _terminar(() => ordenarDesdeSeleccion(context, s))),
                if (sel.lista?.listaPropia case final origen?)
                  _Accion(Icons.drive_file_move_outline, 'Mover',
                      () => _terminar(() => moverAOtraLista(context, s, origen, sel.elegidas))),
                _Accion(Icons.play_arrow_rounded, 'Reproducir', () {
                  s.reproducirLista(context, sel.elegidas);
                  sel.salir();
                }),
                _Accion(Icons.queue_music_rounded, 'A la cola', () {
                  s.reproductor.agregarACola(sel.elegidas);
                  s.avisar('$n ${n == 1 ? 'canción añadida' : 'canciones añadidas'} a la cola');
                  sel.salir();
                }),
                _Accion(Icons.favorite_border_rounded, 'Me gusta',
                    () => _terminar(() => s.guardarSeleccionMeGusta(sel.elegidas))),
              ],
            ),
          ),
        ]),
      ),
    );
  }
}

class _Accion extends StatelessWidget {
  const _Accion(this.icono, this.etiqueta, this.alPulsar, {this.peligro = false});

  final IconData icono;
  final String etiqueta;
  final VoidCallback alPulsar;
  final bool peligro;

  @override
  Widget build(BuildContext context) {
    final color = peligro ? C.error : C.texto;
    return Semantics(
      button: true,
      label: etiqueta,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: alPulsar,
        child: Container(
          width: 70,
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icono, color: color, size: 26),
            const SizedBox(height: 4),
            Text(etiqueta,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: color)),
          ]),
        ),
      ),
    );
  }
}

/// Lo que se elige en la hoja del DJ: un estilo (mezcla sola) o `null` (solo llevarlas a la mesa).
class _Remix {
  const _Remix(this.perfil);
  final PerfilMezcla? perfil;
}

class _HojaRemix extends StatelessWidget {
  const _HojaRemix({required this.cuenta});
  final int cuenta;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 4, 20, 4),
          child: Text('Remix con el DJ de Caudal', style: estiloTituloSeccion),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text(
              'Caudal toma tus $cuenta ${cuenta == 1 ? 'canción' : 'canciones'}, las ordena por tempo y energía y '
              'pone un cambio a cada paso. Después puedes retocarlo a mano.',
              style: estiloSecundario),
        ),
        for (final x in PerfilMezcla.values)
          ListTile(
            enabled: cuenta >= 2,
            leading: Icon(switch (x) {
              PerfilMezcla.suave => Icons.spa_rounded,
              PerfilMezcla.club => Icons.nightlife_rounded,
              PerfilMezcla.rapida => Icons.bolt_rounded,
            }, color: C.acento),
            title: Text('Mezclar · ${x.nombre}', style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(x.ayuda, style: estiloSecundario),
            onTap: () => Navigator.pop(context, _Remix(x)),
          ),
        const Divider(height: 1),
        ListTile(
          leading: const Icon(Icons.library_add_rounded, color: C.texto2),
          title: const Text('Llevar a la mesa sin mezclar', style: TextStyle(fontWeight: FontWeight.w700)),
          subtitle: const Text('Las dejo en el Mezclador para armar la mezcla a mano.', style: estiloSecundario),
          onTap: () => Navigator.pop(context, const _Remix(null)),
        ),
        const SizedBox(height: 8),
      ]),
      ),
    );
  }
}
