import 'package:flutter/material.dart';

import '../../nucleo/coleccion.dart';
import '../comunes.dart';
import '../servicios.dart';
import '../tema.dart';
import 'adn_musical_pagina.dart';
import 'descubrir_pagina.dart';
import 'duplicados_pagina.dart';
import 'etiquetas_pagina.dart';
import 'lista_inteligente_pagina.dart';

/// Una fila de Biblioteca para las listas inteligentes y las herramientas de ordenar tu música
/// (nueva lista inteligente, repetidas por su sonido, arreglar etiquetas).
class ItemOrdenar extends StatelessWidget {
  const ItemOrdenar({super.key, required this.el});
  final Json el;

  static const _iconos = {
    'nueva_inteligente': Icons.auto_awesome_rounded,
    'duplicados': Icons.content_copy_rounded,
    'etiquetas': Icons.sell_rounded,
    'descubrir': Icons.swipe_rounded,
    'adn': Icons.biotech_rounded,
  };

  void _abrir(BuildContext context, Widget pagina) {
    final s = Caudal.leer(context);
    final enPestana = s.abrirEnPestana;
    if (enPestana != null) {
      enPestana(pagina);
    } else {
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => pagina));
    }
  }

  Future<void> _alPulsar(BuildContext context) async {
    final id = '${el['id']}';
    if (el['tipo'] == 'lista_inteligente') return _abrir(context, ListaInteligentePagina(id: id));
    switch (id) {
      case 'nueva_inteligente':
        final hecha = await abrirEditorListaInteligente(context);
        if (hecha != null && context.mounted) _abrir(context, ListaInteligentePagina(id: '${hecha['id']}'));
      case 'duplicados':
        _abrir(context, const DuplicadosPagina());
      case 'etiquetas':
        _abrir(context, const EtiquetasPagina());
      case 'descubrir':
        DescubrirPagina.abrir(context);
      case 'adn':
        AdnMusicalPagina.abrir(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final inteligente = el['tipo'] == 'lista_inteligente';
    final icono = inteligente ? Icons.auto_awesome_rounded : (_iconos['${el['id']}'] ?? Icons.build_rounded);
    return Pulsable(
      escala: 0.985,
      child: InkWell(
        onTap: () => _alPulsar(context),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Esp.lado, 7, Esp.lado, 7),
          child: Row(children: [
            Container(
              width: 60,
              height: 60,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(4),
                gradient: inteligente
                    ? const LinearGradient(colors: [Color(0xFF155E75), Color(0xFF7C5CFF)])
                    : null,
                color: inteligente ? null : C.superficie2,
              ),
              child: Icon(icono, color: inteligente ? Colors.white : C.acento),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${el['titulo'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloTituloFila),
                const SizedBox(height: 3),
                Text('${el['subtitulo'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
              ]),
            ),
            if (!inteligente) const Icon(Icons.chevron_right_rounded, color: C.texto3),
          ]),
        ),
      ),
    );
  }
}
