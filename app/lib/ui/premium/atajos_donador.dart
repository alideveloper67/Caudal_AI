import 'package:flutter/material.dart';

import '../../nucleo/capsula_tiempo.dart';
import '../../nucleo/premium.dart';
import 'capsula_ui.dart';
import 'estilo_premium.dart';
import 'portada_perfil_ui.dart';

/// Las novedades de donador que no son un marco ni un tema: la portada del perfil, la cápsula del tiempo y
/// las dedicatorias (que se mandan desde el chat). Se ve en «Personalizar», con y sin beneficios: sin ellos
/// se puede mirar y probar, pero no guardar.
class AtajosDonador extends StatelessWidget {
  const AtajosDonador({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([Premium.i, CapsulasTiempo.i]),
      builder: (context, _) {
        final activo = Premium.i.activo;
        final n = CapsulasTiempo.i.guardadas.length;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const EncabezadoPremium('Más para donadores', descripcion: 'Tu perfil, recuerdos y canciones dedicadas.'),
          GrupoPremium(children: [
            OpcionPremium(
              icono: Icons.photo_size_select_actual_outlined,
              titulo: 'Portada del perfil',
              descripcion: activo
                  ? 'Tu canción del momento, una letra y tu mascota arriba del perfil'
                  : 'Tu canción del momento, una letra y tu mascota · exclusivo',
              apagada: !activo,
              alTocar: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PortadaPagina())),
            ),
            OpcionPremium(
              icono: Icons.hourglass_empty_rounded,
              titulo: 'Cápsula del tiempo',
              descripcion: n > 0
                  ? '$n ${n == 1 ? 'guardada' : 'guardadas'} · se abren en su fecha'
                  : 'Una canción y un mensaje que Caudal te devuelve en un año · exclusivo',
              apagada: !activo,
              alTocar: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CapsulasPagina())),
            ),
            OpcionPremium(
              icono: Icons.mail_outline_rounded,
              titulo: 'Dedicatorias',
              descripcion: 'Mándale una canción a un amigo con tarjeta y mensaje desde su chat, con el icono del sobre',
              apagada: !activo,
            ),
          ]),
        ]);
      },
    );
  }
}
