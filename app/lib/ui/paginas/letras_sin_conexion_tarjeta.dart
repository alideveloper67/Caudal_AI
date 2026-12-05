import 'package:flutter/material.dart';

import '../../nucleo/letras_sin_conexion.dart';
import '../tema.dart';

/// Cuántas canciones descargadas tienen su letra guardada para verla sin internet
/// (nucleo/letras_sin_conexion.dart), y un botón para buscar las que faltan.
class TarjetaLetrasSinConexion extends StatefulWidget {
  const TarjetaLetrasSinConexion({super.key, this.letras});

  /// Para pruebas: otra instancia en vez de la de la app.
  final LetrasSinConexion? letras;

  @override
  State<TarjetaLetrasSinConexion> createState() => _TarjetaLetrasSinConexionState();
}

class _TarjetaLetrasSinConexionState extends State<TarjetaLetrasSinConexion> {
  LetrasSinConexion get _l => widget.letras ?? LetrasSinConexion.i;

  @override
  void initState() {
    super.initState();
    _l.revisar(); // la cuenta al día al abrir
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _l,
        builder: (context, _) {
          final c = _l.cuenta;
          final faltan = c.descargadas - c.conLetra - c.sinLetra;
          final texto = c.descargadas == 0
              ? 'Cuando descargues canciones, su letra se guarda sola para verla sin internet.'
              : '${c.conLetra} de ${c.descargadas} ${c.descargadas == 1 ? 'descarga tiene' : 'descargas tienen'} '
                  'su letra guardada para verla sin internet.'
                  '${c.sinLetra > 0 ? ' ${c.sinLetra} no ${c.sinLetra == 1 ? 'tiene' : 'tienen'} letra conocida.' : ''}'
                  '${faltan > 0 && !_l.buscando ? ' Las que faltan se buscan solas cuando hay wifi.' : ''}';
          return Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
            decoration: BoxDecoration(
              color: C.superficie,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: C.borde),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(Icons.offline_pin_rounded, color: C.acento),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text('Letras sin conexión', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                ),
                if (_l.buscando)
                  const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
              ]),
              const SizedBox(height: 6),
              Text(texto, style: estiloSecundario),
              if (c.descargadas > 0) ...[
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: c.conLetra / c.descargadas,
                    minHeight: 4,
                    backgroundColor: C.superficie3,
                    valueColor: AlwaysStoppedAnimation(C.acento),
                  ),
                ),
              ],
              if (faltan > 0 && !_l.buscando)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: _l.buscarAhora,
                    icon: const Icon(Icons.download_rounded, size: 18),
                    label: const Text('Buscar las que faltan'),
                  ),
                ),
            ]),
          );
        },
      );
}
