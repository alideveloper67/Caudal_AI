// Anuncio al abrir: «Tu año en Caudal ya está listo».
//
// Es (junto con «Gracias, donador») el único aviso que sale al arrancar (02/12/2026). Una vez por año y
// por teléfono, solo en temporada (diciembre y la primera quincena de enero) y solo si hay música
// suficiente para el resumen (20 escuchas en 3 días). Igual que escritorio/descargador/ui/anuncio_anio.py.
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../nucleo/coleccion.dart';
import '../../nucleo/mixes.dart';
import '../../nucleo/resumen_anual.dart';
import '../paginas/resumen_anual_pagina.dart';
import '../tema.dart';

const String claveAnuncioAnio = 'anuncio_anio_visto';
const Color _oro = Color(0xFFE2B65A);

/// «95 min», «20 h 34 min» o «141 h» (como texto_horas de escritorio).
String textoHorasAnual(int minutos) {
  if (minutos < 120) return '$minutos min';
  final h = minutos ~/ 60, m = minutos % 60;
  return m == 0 ? '$h h' : '$h h ${m.toString().padLeft(2, '0')} min';
}

/// ¿Corresponde mirar si hay resumen? (temporada y no visto este año).
bool tocaAnuncioAnio(int visto, DateTime ahora) => esTemporadaDelResumen(ahora) && visto != anioDelResumen(ahora);

class AnuncioAnio {
  AnuncioAnio._();

  /// Si toca, calcula el resumen y enseña el anuncio; «Verlo ahora» abre la historia. Nunca lanza.
  static Future<void> revisar(BuildContext context, Coleccion coleccion, {String? region, DateTime? ahora}) async {
    try {
      final hoy = ahora ?? DateTime.now();
      final prefs = await SharedPreferences.getInstance();
      if (!tocaAnuncioAnio(prefs.getInt(claveAnuncioAnio) ?? 0, hoy)) return;
      final anio = anioDelResumen(hoy);
      final h = await Historial.leer(coleccion, desde: DateTime(anio - 1));
      final r = ResumenAnual.calcular(h, anio: anio, ahora: hoy, region: region ?? regionPorDefecto);
      if (!r.suficiente || !context.mounted) return;
      await prefs.setInt(claveAnuncioAnio, anio); // antes de enseñarlo: si lo cierran, no vuelve este año
      if (!context.mounted) return;
      final ver = await mostrarAnuncioAnio(context, r);
      if (ver && context.mounted) await ResumenAnualPagina.abrir(context);
    } catch (_) {}
  }
}

/// La hoja: el año, las cifras clave y dos botones. Devuelve true si tocó «Verlo ahora».
Future<bool> mostrarAnuncioAnio(BuildContext context, ResumenAnual r) async {
  final v = await showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: C.panel,
    showDragHandle: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (_) => HojaAnuncioAnio(resumen: r),
  );
  return v == true;
}

class HojaAnuncioAnio extends StatelessWidget {
  const HojaAnuncioAnio({super.key, required this.resumen});
  final ResumenAnual resumen;

  @override
  Widget build(BuildContext context) {
    final r = resumen;
    final partes = [
      '${textoHorasAnual(r.minutos)} de música',
      if (r.artistaTop != null && r.artistaTop!.nombre.isNotEmpty) 'tu artista: ${r.artistaTop!.nombre}',
    ];
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 4, 24, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${r.anio}', style: const TextStyle(color: _oro, fontWeight: FontWeight.w800, letterSpacing: 3, fontSize: 13)),
          const SizedBox(height: 8),
          const Text('Tu año en Caudal ya está listo', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Text(partes.join(' · '), style: const TextStyle(color: C.texto2, fontSize: 13)),
          const SizedBox(height: 10),
          const Text(
              'Tus canciones, tus meses, tu tipo de oyente y la canción de cada estación, en una historia para ver y compartir.',
              style: TextStyle(fontSize: 13.5, height: 1.35)),
          const SizedBox(height: 20),
          Row(children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => Navigator.pop(context, false),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                child: const Text('Después'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton(
                onPressed: () => Navigator.pop(context, true),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                child: const Text('Verlo ahora'),
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}
