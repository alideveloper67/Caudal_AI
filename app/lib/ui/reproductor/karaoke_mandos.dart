// Los mandos del karaoke del teléfono, como los del escritorio (escritorio/descargador/ui/karaoke.py):
//  - [ConsolaKaraoke]: «Escenario / Letra», «Voz y tono» y «Micrófono» en píldoras sobre la letra;
//  - [HojaVozYTono]: Original / Voz baja / Sin voz y el tono de −6 a +6 sin cambiar la velocidad;
//  - [preguntarMicrofono]: qué hace el micrófono antes de pedir el permiso (sin jerga);
//  - [TarjetaResultadoKaraoke]: las estrellas, los puntos y el nivel al terminar, para compartir.

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../nucleo/karaoke_audio.dart';

const _fondoPildora = Color(0x9908090F);

/// Una píldora de los mandos: texto (y su ícono), marcada en blanco.
class PildoraKaraoke extends StatelessWidget {
  const PildoraKaraoke({super.key, required this.texto, required this.icono, required this.alPulsar,
      this.marcada = false, this.ayuda, this.candado = false, this.acento});
  final String texto;
  final IconData icono;
  final VoidCallback? alPulsar;
  final bool marcada, candado;
  final String? ayuda;
  final Color? acento;

  @override
  Widget build(BuildContext context) {
    final color = marcada ? Colors.black : Colors.white;
    final pildora = Material(
      color: marcada ? Colors.white : _fondoPildora,
      shape: const StadiumBorder(side: BorderSide(color: Color(0x26FFFFFF))),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: alPulsar,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40, minWidth: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 13),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icono, size: 18, color: marcada ? (acento ?? Colors.black) : color),
              const SizedBox(width: 6),
              Text(texto, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: color, height: 1.1)),
              if (candado) ...[const SizedBox(width: 5), Icon(Icons.lock_rounded, size: 13, color: color.withValues(alpha: 0.75))],
            ]),
          ),
        ),
      ),
    );
    return Semantics(
      button: true,
      toggled: marcada,
      label: ayuda ?? texto,
      excludeSemantics: true,
      child: Tooltip(message: ayuda ?? texto, child: pildora),
    );
  }
}

/// «Escenario / Letra», «Voz y tono» y «Micrófono». Sin desbordar en 320 px: se achican un poco.
class ConsolaKaraoke extends StatelessWidget {
  const ConsolaKaraoke({
    super.key,
    required this.escenario,
    required this.alVista,
    required this.voz,
    required this.tono,
    required this.alVoz,
    required this.micro,
    required this.alMicro,
    this.conMicro = true,
    this.candado = false,
    this.acento,
    this.enFila = false,
  });

  /// Dentro de una fila que ya se encoge (en horizontal): sin desplazamiento propio.
  final bool enFila;

  final bool escenario;
  final VoidCallback alVista;
  final String voz;
  final int tono;
  final VoidCallback alVoz;
  final bool micro;
  final VoidCallback alMicro;

  /// ¿Hay micrófono para el puntaje en este aparato?
  final bool conMicro;

  /// Sin beneficios de donador: se ven con candado (y explican qué hacen).
  final bool candado;
  final Color? acento;

  @override
  Widget build(BuildContext context) {
    final cambiada = voz != 'original' || tono != 0;
    final textoVoz = cambiada
        ? [if (voz != 'original') vocesKaraokeCortas[voz]!, if (tono != 0) textoTonoKaraoke(tono)].join(' · ')
        : 'Voz y tono';
    final fila = Row(mainAxisSize: MainAxisSize.min, children: [
        PildoraKaraoke(
          texto: escenario ? 'Escenario' : 'Letra entera',
          icono: escenario ? Icons.theater_comedy_rounded : Icons.subject_rounded,
          ayuda: escenario ? 'Ver la letra entera' : 'Ver el escenario',
          alPulsar: alVista,
        ),
        const SizedBox(width: 8),
        PildoraKaraoke(
          texto: textoVoz,
          icono: Icons.record_voice_over_rounded,
          ayuda: 'Bajar o quitar la voz y cambiar el tono',
          marcada: cambiada,
          candado: candado,
          acento: acento,
          alPulsar: alVoz,
        ),
        if (conMicro) ...[
          const SizedBox(width: 8),
          PildoraKaraoke(
            texto: micro ? 'Puntaje activo' : 'Micrófono',
            icono: micro ? Icons.mic_rounded : Icons.mic_none_rounded,
            ayuda: micro ? 'Apagar el micrófono' : 'Cantar con puntaje usando el micrófono',
            marcada: micro,
            candado: candado,
            acento: acento,
            alPulsar: alMicro,
          ),
        ],
      ]);
    if (enFila) return fila;
    // en pantallas angostas se achican un poco: los tres siempre a la vista
    return FittedBox(fit: BoxFit.scaleDown, child: fila);
  }
}

/// La hoja «Voz y tono»: qué voz suena y en qué tono. [puede]: si el motor de este teléfono puede.
class HojaVozYTono extends StatefulWidget {
  const HojaVozYTono({super.key, required this.voz, required this.tono, required this.puede, required this.alCambiar,
      this.motivo = ''});
  final String voz;
  final int tono;
  final bool puede;
  final String motivo;
  final void Function(String voz, int tono) alCambiar;

  static Future<void> abrir(BuildContext context,
          {required String voz, required int tono, required bool puede, String motivo = '',
          required void Function(String voz, int tono) alCambiar}) =>
      showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        backgroundColor: const Color(0xFF14151C),
        builder: (_) => HojaVozYTono(voz: voz, tono: tono, puede: puede, motivo: motivo, alCambiar: alCambiar),
      );

  @override
  State<HojaVozYTono> createState() => _HojaVozYTonoState();
}

class _HojaVozYTonoState extends State<HojaVozYTono> {
  late String _voz = vozValida(widget.voz);
  late int _tono = tonoKaraokeValido(widget.tono);

  void _poner(String v, int t) {
    setState(() {
      _voz = vozValida(v);
      _tono = tonoKaraokeValido(t);
    });
    widget.alCambiar(_voz, _tono);
  }

  @override
  Widget build(BuildContext context) {
    const titulo = TextStyle(fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: -0.3);
    const ayuda = TextStyle(fontSize: 13.5, color: Color(0xB3FFFFFF), height: 1.4);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(22, 0, 22, 22),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          const Text('Voz y tono', style: titulo),
          const SizedBox(height: 6),
          if (!widget.puede) ...[
            Text(widget.motivo.isEmpty ? 'En este teléfono no se puede cambiar la voz ni el tono.' : widget.motivo, style: ayuda),
          ] else ...[
            const Text('Casi todas las canciones llevan la voz en el centro. Al bajarla queda la música para que cantes tú; '
                'en algunas grabaciones se sigue oyendo un poco.', style: ayuda),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<String>(
                showSelectedIcon: false,
                segments: [
                  for (final c in vocesKaraoke.keys) ButtonSegment(value: c, label: Text(vocesKaraokeCortas[c]!, maxLines: 1)),
                ],
                selected: {_voz},
                onSelectionChanged: (s) => _poner(s.first, _tono),
              ),
            ),
            const SizedBox(height: 22),
            Row(children: [
              const Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Tono', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  SizedBox(height: 2),
                  Text('Más grave o más agudo, a la misma velocidad', style: ayuda),
                ]),
              ),
              IconButton.filledTonal(
                tooltip: 'Bajar el tono',
                onPressed: _tono > -tonoKaraokeMax ? () => _poner(_voz, _tono - 1) : null,
                icon: const Icon(Icons.remove_rounded),
              ),
              SizedBox(
                width: 54,
                child: Text(_tono == 0 ? '0' : '${_tono > 0 ? '+' : ''}$_tono',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, fontFeatures: [ui.FontFeature.tabularFigures()])),
              ),
              IconButton.filledTonal(
                tooltip: 'Subir el tono',
                onPressed: _tono < tonoKaraokeMax ? () => _poner(_voz, _tono + 1) : null,
                icon: const Icon(Icons.add_rounded),
              ),
            ]),
            if (_voz != 'original' || _tono != 0) ...[
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => _poner('original', 0),
                  icon: const Icon(Icons.undo_rounded, size: 18),
                  label: const Text('Dejarla como suena'),
                ),
              ),
            ],
            const SizedBox(height: 6),
            const Text('Al salir del karaoke la canción vuelve a sonar como siempre.', style: ayuda),
          ],
        ]),
      ),
    );
  }
}

/// Antes de pedir el permiso: qué hace el micrófono. Devuelve si la persona quiere seguir.
Future<bool> preguntarMicrofono(BuildContext context) async {
  final si = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      icon: const Icon(Icons.mic_rounded, size: 30),
      title: const Text('Cantar con puntaje'),
      content: const Text(
        'Caudal escucha qué tan fuerte cantas mientras suena cada verso para darte puntos. '
        'No graba tu voz, no guarda nada y nada sale de tu teléfono. '
        'Al tocar «Seguir», tu teléfono te preguntará si das permiso para usar el micrófono.',
        style: TextStyle(height: 1.4),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(c).pop(false), child: const Text('Ahora no')),
        FilledButton(onPressed: () => Navigator.of(c).pop(true), child: const Text('Seguir')),
      ],
    ),
  );
  return si ?? false;
}

/// El medidor del micrófono: los puntos, la racha y cuánto se oye ahora (arriba a la izquierda).
class MedidorMicrofono extends StatelessWidget {
  const MedidorMicrofono({super.key, required this.tic, required this.puntos, required this.racha,
      required this.nivel, required this.cantando, required this.acento});

  /// Cambia ~20 veces por segundo mientras el micrófono escucha.
  final Listenable tic;
  final int Function() puntos, racha;
  final double Function() nivel;
  final bool Function() cantando;
  final Color acento;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: ListenableBuilder(
          listenable: tic,
          builder: (context, _) {
            final n = (nivel() * 9).clamp(0.0, 1.0);
            final r = racha();
            return Semantics(
              label: 'Puntaje: ${puntos()} puntos',
              child: Container(
                width: 190,
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
                decoration: BoxDecoration(color: const Color(0xA608090F), borderRadius: BorderRadius.circular(18)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text('${puntos()}',
                            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900, height: 1,
                                fontFeatures: [ui.FontFeature.tabularFigures()])),
                      ),
                    ),
                    const SizedBox(width: 5),
                    const Text('puntos', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xBFFFFFFF))),
                    const SizedBox(width: 8),
                    Expanded(
                      child: r < 2
                          ? const SizedBox.shrink()
                          : FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: Text('racha ×$r',
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color.lerp(acento, Colors.white, 0.25))),
                            ),
                    ),
                  ]),
                  const SizedBox(height: 7),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: SizedBox(
                      height: 7,
                      child: Stack(children: [
                        const Positioned.fill(child: ColoredBox(color: Color(0x28FFFFFF))),
                        FractionallySizedBox(
                          widthFactor: math.max(0.05, n),
                          child: ColoredBox(color: cantando() ? acento : const Color(0x82FFFFFF)),
                        ),
                      ]),
                    ),
                  ),
                ]),
              ),
            );
          },
        ),
      );
}

/// La tarjeta del resultado: estrellas, puntos, nivel y la canción. Es la misma imagen que se comparte.
class TarjetaResultadoKaraoke extends StatelessWidget {
  const TarjetaResultadoKaraoke({super.key, required this.r, required this.acento, required this.acento2});
  final ResultadoKaraoke r;
  final Color acento, acento2;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 320,
      padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color.lerp(acento, Colors.black, 0.55)!, const Color(0xFF0B0C14), Color.lerp(acento2, Colors.black, 0.6)!],
        ),
        border: Border.all(color: const Color(0x2EFFFFFF)),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('KARAOKE EN CAUDAL',
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 2.2, color: Color(0x99FFFFFF))),
        const SizedBox(height: 14),
        Row(mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < 5; i++)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Icon(Icons.star_rounded, size: 38, color: i < r.estrellas ? const Color(0xFFFFD84A) : const Color(0x24FFFFFF)),
            ),
        ]),
        const SizedBox(height: 8),
        Text(r.nivel,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900, letterSpacing: -0.4, height: 1.15)),
        const SizedBox(height: 4),
        Text('${r.puntos} puntos', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Color.lerp(acento, Colors.white, 0.45))),
        const SizedBox(height: 10),
        Text('Cantaste el ${r.porcentaje} % de lo que tocaba'
            '${r.mejorRacha >= 2 ? ' · mejor racha ×${r.mejorRacha}' : ''}',
            textAlign: TextAlign.center, style: const TextStyle(fontSize: 13, color: Color(0xCCFFFFFF), height: 1.35)),
        if (r.titulo.isNotEmpty) ...[
          const SizedBox(height: 14),
          const Divider(height: 1, color: Color(0x22FFFFFF)),
          const SizedBox(height: 12),
          Text(r.titulo, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
          if (r.artista.isNotEmpty)
            Text(r.artista, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: Color(0xB3FFFFFF))),
        ],
      ]),
    );
  }
}

/// El resultado sobre el escenario: la tarjeta, «Compartir» y «Cerrar».
class ResultadoKaraokeVista extends StatefulWidget {
  const ResultadoKaraokeVista({super.key, required this.r, required this.acento, required this.acento2, required this.alCerrar});
  final ResultadoKaraoke r;
  final Color acento, acento2;
  final VoidCallback alCerrar;

  @override
  State<ResultadoKaraokeVista> createState() => _ResultadoKaraokeVistaState();
}

class _ResultadoKaraokeVistaState extends State<ResultadoKaraokeVista> {
  final _llave = GlobalKey();
  bool _ocupado = false;

  Future<void> _compartir() async {
    if (_ocupado) return;
    setState(() => _ocupado = true);
    final r = widget.r;
    final texto = '${r.nivel}: ${r.puntos} puntos cantando «${r.titulo}»${r.artista.isEmpty ? '' : ' de ${r.artista}'} en Caudal';
    try {
      final ro = _llave.currentContext?.findRenderObject();
      if (ro is! RenderRepaintBoundary) throw StateError('sin tarjeta');
      final img = await ro.toImage(pixelRatio: 3);
      final datos = await img.toByteData(format: ui.ImageByteFormat.png);
      img.dispose();
      if (datos == null) throw StateError('sin imagen');
      final bytes = datos.buffer.asUint8List();
      final nombre = 'caudal_karaoke_${DateTime.now().millisecondsSinceEpoch}.png';
      XFile adjunto;
      if (kIsWeb) {
        adjunto = XFile.fromData(bytes, mimeType: 'image/png', name: nombre);
      } else {
        final dir = await getTemporaryDirectory();
        final f = File(p.join(dir.path, nombre));
        await f.writeAsBytes(bytes, flush: true);
        adjunto = XFile(f.path, mimeType: 'image/png');
      }
      await SharePlus.instance.share(ShareParams(files: [adjunto], text: texto));
    } catch (_) {
      // si la imagen no sale, al menos el texto
      try {
        await SharePlus.instance.share(ShareParams(text: texto));
      } catch (_) {}
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      scopesRoute: true,
      explicitChildNodes: true,
      label: 'Resultado del karaoke',
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: RepaintBoundary(
                key: _llave,
                child: TarjetaResultadoKaraoke(r: widget.r, acento: widget.acento, acento2: widget.acento2),
              ),
            ),
            const SizedBox(height: 14),
            Wrap(spacing: 10, runSpacing: 8, alignment: WrapAlignment.center, children: [
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black),
                onPressed: _ocupado ? null : _compartir,
                icon: const Icon(Icons.ios_share_rounded, size: 18),
                label: const Text('Compartir'),
              ),
              OutlinedButton(
                style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Color(0x66FFFFFF))),
                onPressed: widget.alCerrar,
                child: const Text('Seguir cantando'),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}
