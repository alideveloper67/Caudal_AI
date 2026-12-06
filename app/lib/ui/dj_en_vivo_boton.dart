// El interruptor «DJ en vivo» (en la hoja de la cola y en la de «Mezcla DJ»): la cola de siempre suena como un set,
// cada canción mezclada con la siguiente al compás. Debajo, en palabras de la app, cómo va la siguiente.
// La pantalla lee el ajuste y el aviso estático de DjEnVivo: no le pregunta nada al reproductor (así se puede
// probar sin motor de sonido) y solo le habla al tocar el interruptor.

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../nucleo/set_dj.dart';
import '../reproduccion/dj_en_vivo.dart';
import 'cambios_guardados_hoja.dart';
import 'paginas/cola_hoja.dart' show ColaLista;
import 'plataforma.dart';
import 'servicios.dart';
import 'tema.dart';

/// El interruptor tal cual (sin servicios): lo que se ve y lo que pasa al tocarlo.
class InterruptorDjEnVivo extends StatelessWidget {
  const InterruptorDjEnVivo({super.key, required this.encendido, required this.aviso, required this.alCambiar});

  final bool encendido;
  final String aviso;
  final ValueChanged<bool> alCambiar;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: const ValueKey('dj-en-vivo'),
          borderRadius: BorderRadius.circular(14),
          onTap: () => alCambiar(!encendido),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
            child: Row(children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: encendido ? C.acento.withValues(alpha: 0.18) : C.superficie2,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.album_rounded, size: 22, color: encendido ? C.acento : C.texto2),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  const Text('DJ en vivo', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(aviso,
                      key: const ValueKey('dj-en-vivo-aviso'),
                      style: estiloSecundario,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis),
                ]),
              ),
              const SizedBox(width: 4),
              Switch(value: encendido, onChanged: alCambiar),
            ]),
          ),
        ),
      ),
    );
  }
}

/// El interruptor unido a los ajustes y al reproductor (no se muestra en la web).
class DjEnVivoCola extends StatelessWidget {
  const DjEnVivoCola({super.key});

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) return const SizedBox.shrink();
    final s = Caudal.of(context);
    final r = s.reproductor;
    return ListenableBuilder(
      listenable: Listenable.merge([s.ajustes, DjEnVivo.aviso, r]),
      builder: (context, _) {
        final encendido = s.ajustes.sino('dj_en_vivo');
        return Column(mainAxisSize: MainAxisSize.min, children: [
          InterruptorDjEnVivo(
            encendido: encendido,
            aviso: encendido ? DjEnVivo.aviso.value : DjEnVivo.textoApagado,
            alCambiar: (v) {
              Haptico.toque();
              r.ponerDjEnVivo(v);
            },
          ),
          if (encendido && r.actual != null)
            AccionesDjEnVivo(
              plantilla: r.plantillaDj,
              alPlantilla: () async {
                final c = await elegirPlantillaDj(context, actual: r.plantillaDj, titulo: 'Plantilla para el próximo cambio');
                if (c != null) r.fijarPlantillaDj(c.isEmpty ? null : c);
              },
              alQueSigue: () => ColaLista.queSigue(context),
              alGuardados: () => abrirCambiosGuardados(context),
            ),
        ]);
      },
    );
  }
}

/// Bajo el interruptor encendido: la plantilla del próximo cambio, «¿Qué sigue?» y los cambios guardados.
class AccionesDjEnVivo extends StatelessWidget {
  const AccionesDjEnVivo(
      {super.key, this.plantilla, required this.alPlantilla, required this.alQueSigue, required this.alGuardados});
  final String? plantilla;
  final VoidCallback alPlantilla;
  final VoidCallback alQueSigue;
  final VoidCallback alGuardados;

  @override
  Widget build(BuildContext context) {
    final pl = plantillaDj(plantilla);
    return Padding(
      padding: const EdgeInsets.fromLTRB(62, 0, 8, 6),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Wrap(spacing: 8, runSpacing: 4, children: [
          ActionChip(
            key: const ValueKey('dj-plantilla'),
            avatar: const Icon(Icons.tune_rounded, size: 18),
            label: Text(pl == null ? 'Próximo cambio: lo elige el DJ' : 'Próximo cambio: ${pl.nombre}'),
            onPressed: alPlantilla,
          ),
          ActionChip(
            key: const ValueKey('dj-que-sigue'),
            avatar: const Icon(Icons.donut_large_rounded, size: 18),
            label: const Text('¿Qué sigue?'),
            onPressed: alQueSigue,
          ),
          ActionChip(
            key: const ValueKey('dj-guardados'),
            avatar: const Icon(Icons.bookmark_outline_rounded, size: 18),
            label: const Text('Tus cambios guardados'),
            onPressed: alGuardados,
          ),
        ]),
      ),
    );
  }
}
