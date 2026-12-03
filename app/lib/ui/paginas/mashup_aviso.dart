import 'package:flutter/material.dart';

import '../tema.dart';
import 'subir_musica_comunidad.dart';

/// «Mashup automático» en el teléfono: la voz de una canción sobre la música de
/// otra se hace en Caudal para PC (hay que separar la voz de la música, y eso el
/// teléfono no lo hace). Aquí se explica y, si alguien lo compartió en la
/// Comunidad, se escucha desde allí (no hay otro camino del PC al teléfono para
/// las canciones del disco: no se sincronizan).
///
/// `const MashupEnPc()` es un acceso como los de la mesa vacía del Mezclador; al
/// pulsarlo sale una hoja con la explicación y «Abrir la Comunidad».
class MashupEnPc extends StatelessWidget {
  const MashupEnPc({super.key});

  static const titulo = 'Mashup automático';
  static const resumen = 'Se crea en Caudal para PC; compartido en la Comunidad, se escucha aquí';

  static Future<void> explicar(BuildContext context) => showModalBottomSheet<void>(
        context: context,
        backgroundColor: C.superficie,
        isScrollControlled: true,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
        builder: (ctx) => const _HojaMashup(),
      );

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: Esp.s),
        child: Material(
          color: C.superficie2,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => explicar(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(children: [
                Icon(Icons.mic_external_on_rounded, color: C.acento),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      const Flexible(
                        child: Text(titulo,
                            style: TextStyle(fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: C.texto3),
                        ),
                        child: const Text('En el PC',
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: C.texto2)),
                      ),
                    ]),
                    const Text(resumen, style: estiloSecundario),
                  ]),
                ),
                const Icon(Icons.chevron_right_rounded, color: C.texto3),
              ]),
            ),
          ),
        ),
      );
}

class _HojaMashup extends StatelessWidget {
  const _HojaMashup();

  @override
  Widget build(BuildContext context) {
    Widget paso(IconData icono, String texto) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icono, size: 20, color: C.acento),
            const SizedBox(width: 12),
            Expanded(child: Text(texto, style: const TextStyle(height: 1.35))),
          ]),
        );
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Esp.lado, 0, Esp.lado, Esp.l),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          const Text(MashupEnPc.titulo, style: estiloTituloSeccion),
          const SizedBox(height: 6),
          const Text(
              'La voz de una canción sobre la música de otra, a compás y en el mismo tono. '
              'Para hacerlo hay que separar la voz de la música, y eso solo lo hace Caudal para PC.',
              style: estiloSecundario),
          const SizedBox(height: Esp.m),
          paso(Icons.computer_rounded, 'En el PC: abre el Mezclador y pulsa «Mashup automático». Caudal elige '
              'las parejas que encajan y lo monta.'),
          paso(Icons.ios_share_rounded, 'Cuando esté listo, pulsa «Compartir» para subirlo a la Comunidad.'),
          paso(Icons.headphones_rounded, 'En el teléfono: búscalo en la Comunidad (por su título o escribiendo '
              '«mashup») y escúchalo aquí.'),
          const SizedBox(height: Esp.s),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(shape: const StadiumBorder()),
              onPressed: () {
                final nav = Navigator.of(context);
                nav.pop();
                nav.push(MaterialPageRoute<void>(builder: (_) => const ComunidadPagina()));
              },
              icon: const Icon(Icons.groups_rounded),
              label: const Text('Abrir la Comunidad'),
            ),
          ),
        ]),
      ),
    );
  }
}
