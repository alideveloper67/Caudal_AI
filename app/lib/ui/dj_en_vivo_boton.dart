// El interruptor «DJ en vivo» (en la hoja de la cola y en la de «Mezcla DJ»): la cola de siempre suena como un set,
// cada canción mezclada con la siguiente al compás. Debajo, en palabras de la app, cómo va la siguiente.
// La pantalla lee el ajuste y el aviso estático de DjEnVivo: no le pregunta nada al reproductor (así se puede
// probar sin motor de sonido) y solo le habla al tocar el interruptor.

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../reproduccion/dj_en_vivo.dart';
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
    return ListenableBuilder(
      listenable: Listenable.merge([s.ajustes, DjEnVivo.aviso]),
      builder: (context, _) {
        final encendido = s.ajustes.sino('dj_en_vivo');
        return InterruptorDjEnVivo(
          encendido: encendido,
          aviso: encendido ? DjEnVivo.aviso.value : DjEnVivo.textoApagado,
          alCambiar: (v) {
            Haptico.toque();
            s.reproductor.ponerDjEnVivo(v);
          },
        );
      },
    );
  }
}
