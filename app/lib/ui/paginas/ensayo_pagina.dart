// Modo ensayo (para músicos): tempo sin cambiar el tono, tono sin cambiar el tempo, bucle A–B sobre la forma de
// onda con vueltas, cuenta previa y metrónomo al BPM guardado, y bajar el bajo. Se abre desde el reproductor.
//
// Lo que el teléfono no puede (su libmpv no trae los filtros) se dice en la propia pantalla: quitar la voz o la
// batería y escuchar cada parte sola es de Caudal para PC (ver nucleo/separacion.dart y nucleo/ensayo.dart).

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../../nucleo/analizador_ritmo.dart';
import '../../nucleo/coleccion.dart' show Json;
import '../../nucleo/ensayo.dart';
import '../../nucleo/ensayo_control.dart';
import '../plataforma.dart';
import '../servicios.dart';
import '../tema.dart';

/// Cómo se saca la forma de onda de un archivo (se cambia en las pruebas).
typedef CargarOnda = Future<List<double>?> Function(String origen);

class EnsayoPagina extends StatefulWidget {
  const EnsayoPagina({super.key, this.cargarOnda, this.tic});

  final CargarOnda? cargarOnda;
  final TicEnsayo? tic;

  static Future<void> abrir(BuildContext context) {
    final s = Caudal.leer(context);
    if (s.reproductor.actual == null) {
      s.avisar('Pon algo a sonar para ensayarlo');
      return Future.value();
    }
    return Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const EnsayoPagina()));
  }

  @override
  State<EnsayoPagina> createState() => _EnsayoPaginaState();
}

class _EnsayoPaginaState extends State<EnsayoPagina> {
  ControlEnsayo? _c;
  AnalizadorRitmo? _ritmo;
  List<double>? _onda;
  String _claveOnda = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c != null) return;
    final s = Caudal.leer(context);
    final a = AnalizadorRitmo(s.coleccion);
    _ritmo = a..addListener(_refrescar);
    unawaited(a.cargar().catchError((_) {}));
    _c = ControlEnsayo(s.reproductor, ritmoDe: a.de, tic: widget.tic)
      ..addListener(_alControl)
      ..entrar();
    _pedirOnda();
  }

  @override
  void dispose() {
    final c = _c!;
    c.removeListener(_alControl);
    _ritmo?.removeListener(_refrescar);
    unawaited(c.salir().whenComplete(c.dispose));
    super.dispose();
  }

  void _refrescar() {
    if (mounted) setState(() {});
  }

  void _alControl() {
    _refrescar();
    if ('${_c!.pista?['clave'] ?? ''}' != _claveOnda) _pedirOnda();
  }

  /// La forma de onda solo de lo que ya está en el teléfono (descargado o con copia): nada de bajar la canción
  /// entera para dibujarla. Sin archivo, la barra es una línea de tiempo.
  void _pedirOnda() {
    final p = _c!.pista;
    _claveOnda = '${p?['clave'] ?? ''}';
    _onda = null;
    if (p == null) return;
    final origen = _origenLocal(p);
    if (origen == null) return;
    final clave = _claveOnda;
    (widget.cargarOnda ?? ondaDeArchivo)(origen).then((o) {
      if (mounted && clave == _claveOnda) setState(() => _onda = o);
    }).catchError((_) {});
  }

  String? _origenLocal(Json p) {
    try {
      final s = Caudal.leer(context);
      final archivo = p['archivo'];
      if (archivo is String && archivo.isNotEmpty && s.coleccion.estaDescargada(p)) return archivo;
      final copia = s.coleccion.copiaLocal('${p['video_id'] ?? ''}')?['archivo'];
      if (copia is String && copia.isNotEmpty) return copia;
    } catch (_) {}
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final c = _c!;
    final p = c.pista;
    return Scaffold(
      backgroundColor: C.fondo,
      appBar: AppBar(
        backgroundColor: C.fondo,
        title: const Text('Modo ensayo'),
        actions: [
          IconButton(
            key: const Key('ensayo-normal'),
            tooltip: 'Todo como al principio',
            icon: const Icon(Icons.restart_alt_rounded),
            onPressed: () async {
              await c.ponerTempo(100);
              await c.ponerTono(0);
              await c.todoNormal();
              await c.limpiarBucle();
            },
          ),
        ],
      ),
      body: Stack(children: [
        ListView(
          padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.s, Esp.lado, Esp.xxl),
          children: [
            Text('${p?['titulo'] ?? ''}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleMedium),
            Text('${p?['artista'] ?? ''}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: C.texto2)),
            const SizedBox(height: Esp.m),
            _Onda(c: c, picos: _onda),
            const SizedBox(height: Esp.s),
            _Transporte(c: c),
            const SizedBox(height: Esp.l),
            _TarjetaTempo(c: c),
            _TarjetaTono(c: c),
            _TarjetaBucle(c: c),
            _TarjetaPartes(c: c),
          ],
        ),
        if (c.cuenta != null)
          Positioned.fill(
            child: IgnorePointer(
              child: ColoredBox(
                color: Colors.black54,
                child: Center(
                  child: Text('${c.cuenta}',
                      key: const Key('ensayo-cuenta'),
                      style: TextStyle(fontSize: 120, fontWeight: FontWeight.w800, color: C.acento)),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

/// Saca los picos de un archivo con el ffmpeg de la app (mono a 8 kHz, en un hilo aparte).
Future<List<double>?> ondaDeArchivo(String origen) async {
  if (kIsWeb) return null;
  File? salida;
  try {
    final tmp = await getTemporaryDirectory();
    salida = File('${tmp.path}/onda_${origen.hashCode.abs()}.raw');
    final sesion = await FFmpegKit.executeWithArguments(
        ['-y', '-v', 'error', '-i', origen, '-vn', '-ac', '1', '-ar', '$tasaOnda', '-f', 's16le', salida.path]);
    if (!ReturnCode.isSuccess(await sesion.getReturnCode())) return null;
    return await compute(_picosDe, await salida.readAsBytes());
  } catch (_) {
    return null;
  } finally {
    try {
      await salida?.delete();
    } catch (_) {}
  }
}

List<double> _picosDe(Uint8List bytes) {
  final d = ByteData.sublistView(bytes);
  final n = bytes.length ~/ 2;
  final m = Float64List(n);
  for (var i = 0; i < n; i++) {
    m[i] = d.getInt16(i * 2, Endian.little) / 32768.0;
  }
  return picos(m, 800);
}

// ------------------------------------------------------------ piezas

class _Tarjeta extends StatelessWidget {
  const _Tarjeta({required this.titulo, required this.hijos, this.derecha});

  final String titulo;
  final Widget? derecha;
  final List<Widget> hijos;

  @override
  Widget build(BuildContext context) {
    // Material (no un Container pintado): los interruptores de dentro dibujan su toque sobre él
    return Padding(
      padding: const EdgeInsets.only(bottom: Esp.m),
      child: Material(
        color: C.superficie,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: C.borde)),
        child: Padding(
      padding: const EdgeInsets.all(Esp.m),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(titulo, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
          ?derecha,
        ]),
        const SizedBox(height: Esp.s),
        ...hijos,
      ]),
        ),
      ),
    );
  }
}

class _Nota extends StatelessWidget {
  const _Nota(this.texto);
  final String texto;

  @override
  Widget build(BuildContext context) =>
      Padding(padding: const EdgeInsets.only(top: Esp.xs), child: Text(texto, style: const TextStyle(color: C.texto3, fontSize: 12.5)));
}

Widget _ficha(String texto, bool elegida, VoidCallback? alPulsar, {Key? key}) => ChoiceChip(
      key: key,
      label: Text(texto),
      selected: elegida,
      onSelected: alPulsar == null ? null : (_) => alPulsar(),
    );

class _Transporte extends StatelessWidget {
  const _Transporte({required this.c});
  final ControlEnsayo c;

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      ValueListenableBuilder<Duration>(
        valueListenable: c.r.posicion,
        builder: (_, pos, _) => Row(children: [
          Text(tiempoEnsayo(pos.inMilliseconds / 1000), style: const TextStyle(color: C.texto2)),
          const Spacer(),
          Flexible(
            child: Text(c.bucle.listo ? (c.repetir ? c.bucle.texto() : 'Bucle en pausa') : 'Sin bucle',
                key: const Key('ensayo-bucle-texto'),
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: c.bucle.listo && c.repetir ? C.acento : C.texto3)),
          ),
          const Spacer(),
          Text(tiempoEnsayo(c.bucle.duracion), style: const TextStyle(color: C.texto2)),
        ]),
      ),
      const SizedBox(height: Esp.s),
      Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
        IconButton(
            tooltip: 'Ir a A',
            iconSize: 30,
            onPressed: c.bucle.a == null ? null : () => c.irA(c.bucle.a!),
            icon: const Icon(Icons.first_page_rounded)),
        IconButton(tooltip: 'Atrás 5 s', iconSize: 30, onPressed: () => c.saltar(-5), icon: const Icon(Icons.replay_5_rounded)),
        ValueListenableBuilder<bool>(
          valueListenable: c.pulsoVisto,
          builder: (_, pulso, _) => AnimatedContainer(
            duration: const Duration(milliseconds: 60),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              boxShadow: pulso ? [BoxShadow(color: C.acento.withValues(alpha: 0.7), blurRadius: 22)] : const [],
            ),
            child: IconButton.filled(
              key: const Key('ensayo-play'),
              tooltip: c.sonando ? 'Pausa' : (c.conCuentaPrevia && c.pulso != null ? 'Contar y tocar' : 'Tocar'),
              iconSize: 40,
              style: IconButton.styleFrom(backgroundColor: C.acento, foregroundColor: C.acentoTexto),
              onPressed: () {
                Haptico.toque();
                c.reproducirPausar();
              },
              icon: Icon(c.sonando || c.cuenta != null ? Icons.pause_rounded : Icons.play_arrow_rounded),
            ),
          ),
        ),
        IconButton(tooltip: 'Adelante 5 s', iconSize: 30, onPressed: () => c.saltar(5), icon: const Icon(Icons.forward_5_rounded)),
        IconButton(
            tooltip: c.repetir ? 'Dejar de repetir' : 'Repetir el tramo',
            iconSize: 30,
            onPressed: c.bucle.listo ? c.alternarRepetir : null,
            icon: Icon(Icons.repeat_rounded, color: c.bucle.listo && c.repetir ? C.acento : null)),
      ]),
    ]);
  }
}

class _TarjetaTempo extends StatelessWidget {
  const _TarjetaTempo({required this.c});
  final ControlEnsayo c;

  @override
  Widget build(BuildContext context) {
    return _Tarjeta(
      titulo: 'Tempo',
      derecha: Text('${c.tempo} %',
          key: const Key('ensayo-tempo'), style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: C.acento)),
      hijos: [
        Row(children: [
          IconButton(
              key: const Key('ensayo-tempo-menos'),
              tooltip: 'Más lento',
              onPressed: () => c.ponerTempo(c.tempo - tempoPaso),
              icon: const Icon(Icons.remove_rounded)),
          Expanded(
            child: Slider(
              value: c.tempo.toDouble(),
              min: tempoMin.toDouble(),
              max: tempoMax.toDouble(),
              divisions: (tempoMax - tempoMin) ~/ tempoPasoFino,
              label: '${c.tempo} %',
              onChanged: (v) => c.ponerTempo(v.round()),
            ),
          ),
          IconButton(
              key: const Key('ensayo-tempo-mas'),
              tooltip: 'Más rápido',
              onPressed: () => c.ponerTempo(c.tempo + tempoPaso),
              icon: const Icon(Icons.add_rounded)),
        ]),
        Wrap(spacing: Esp.s, runSpacing: Esp.xs, children: [
          for (final v in const [50, 75, 90, 100]) _ficha('$v %', c.tempo == v, () => c.ponerTempo(v)),
        ]),
        const _Nota('Sin cambiar el tono. Toca el número del deslizador de 1 en 1; los botones van de 5 en 5.'),
      ],
    );
  }
}

class _TarjetaTono extends StatelessWidget {
  const _TarjetaTono({required this.c});
  final ControlEnsayo c;

  @override
  Widget build(BuildContext context) {
    final puede = c.puedeSonido;
    return _Tarjeta(
      titulo: 'Tono',
      hijos: [
        Row(children: [
          IconButton.filledTonal(
              key: const Key('ensayo-tono-menos'),
              tooltip: 'Medio tono abajo',
              iconSize: 28,
              onPressed: puede && c.tono > -tonoMax ? () => c.ponerTono(c.tono - 1) : null,
              icon: const Icon(Icons.remove_rounded)),
          Expanded(
            child: Text(textoTono(c.tono),
                key: const Key('ensayo-tono'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: c.tono == 0 ? C.texto : C.acento)),
          ),
          IconButton.filledTonal(
              key: const Key('ensayo-tono-mas'),
              tooltip: 'Medio tono arriba',
              iconSize: 28,
              onPressed: puede && c.tono < tonoMax ? () => c.ponerTono(c.tono + 1) : null,
              icon: const Icon(Icons.add_rounded)),
        ]),
        const SizedBox(height: Esp.xs),
        Wrap(spacing: Esp.s, runSpacing: Esp.xs, children: [
          _ficha('−1 octava', c.tono == -12, puede ? () => c.ponerTono(-12) : null),
          _ficha('Original', c.tono == 0, puede ? () => c.ponerTono(0) : null),
          _ficha('+1 octava', c.tono == 12, puede ? () => c.ponerTono(12) : null),
        ]),
        _Nota(puede
            ? 'Sin cambiar el tempo, de −12 a +12 semitonos.'
            : 'Con este motor de sonido no se puede cambiar el tono (el tempo sí).'),
      ],
    );
  }
}

class _TarjetaBucle extends StatelessWidget {
  const _TarjetaBucle({required this.c});
  final ControlEnsayo c;

  @override
  Widget build(BuildContext context) {
    final b = c.bucle;
    final pulso = c.pulso;
    Widget empuje(String cual, double s, String texto) => OutlinedButton(
          onPressed: (cual == 'a' ? b.a : b.b) == null ? null : () => c.empujar(cual, s),
          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40), padding: const EdgeInsets.symmetric(horizontal: 10)),
          child: Text(texto),
        );
    return _Tarjeta(
      titulo: 'Bucle A–B',
      derecha: b.listo
          ? TextButton(key: const Key('ensayo-bucle-quitar'), onPressed: c.limpiarBucle, child: const Text('Quitar'))
          : null,
      hijos: [
        Row(children: [
          Expanded(
            child: FilledButton.tonal(
              key: const Key('ensayo-poner-a'),
              onPressed: c.ponerA,
              style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
              child: Text(b.a == null ? 'Poner A' : 'A ${tiempoEnsayo(b.a!)}'),
            ),
          ),
          const SizedBox(width: Esp.s),
          Expanded(
            child: FilledButton.tonal(
              key: const Key('ensayo-poner-b'),
              onPressed: c.ponerB,
              style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
              child: Text(b.b == null ? 'Poner B' : 'B ${tiempoEnsayo(b.b!)}'),
            ),
          ),
        ]),
        const SizedBox(height: Esp.s),
        Wrap(spacing: Esp.xs, runSpacing: Esp.xs, children: [
          empuje('a', -0.1, 'A −0,1'),
          empuje('a', 0.1, 'A +0,1'),
          empuje('b', -0.1, 'B −0,1'),
          empuje('b', 0.1, 'B +0,1'),
        ]),
        const SizedBox(height: Esp.s),
        Row(children: [
          const Text('Vueltas'),
          const SizedBox(width: Esp.m),
          Expanded(
            child: Wrap(spacing: Esp.xs, runSpacing: Esp.xs, children: [
              for (final n in const [0, 2, 4, 8])
                _ficha(n == 0 ? 'Sin fin' : '$n', b.vueltas == n, () => c.ponerVueltas(n), key: Key('ensayo-vueltas-$n')),
            ]),
          ),
        ]),
        SwitchListTile(
          key: const Key('ensayo-cuenta-previa'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Cuenta previa'),
          subtitle: const Text('4 tiempos antes de entrar'),
          value: c.conCuentaPrevia,
          onChanged: pulso == null ? null : (_) => c.alternarCuentaPrevia(),
        ),
        SwitchListTile(
          key: const Key('ensayo-metronomo'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Metrónomo'),
          subtitle: const Text('Un golpe en cada tiempo, al ritmo de la canción'),
          value: c.metronomo,
          onChanged: pulso == null ? null : (_) => c.alternarMetronomo(),
        ),
        _Nota(pulso == null
            ? 'Sin BPM todavía: analiza su ritmo en el Mezclador (o escríbelo a mano) para la cuenta y el metrónomo.'
            : '${pulso.$1.round()} BPM (del análisis guardado). Toca y arrastra en la onda para marcar el tramo.'),
      ],
    );
  }
}

class _TarjetaPartes extends StatelessWidget {
  const _TarjetaPartes({required this.c});
  final ControlEnsayo c;

  @override
  Widget build(BuildContext context) {
    final puede = c.puedeSonido;
    final sinBajo = c.mezcla.silencio['bajo']!;
    return _Tarjeta(
      titulo: 'Partes',
      derecha: c.mezcla.esNormal
          ? null
          : TextButton(key: const Key('ensayo-partes-normal'), onPressed: c.todoNormal, child: const Text('Todo normal')),
      hijos: [
        Row(children: [
          const SizedBox(width: 72, child: Text('Bajo', style: TextStyle(fontWeight: FontWeight.w600))),
          Expanded(
            child: Slider(
              key: const Key('ensayo-bajo'),
              value: sinBajo ? 0 : c.mezcla.volumen['bajo']!,
              onChanged: puede && !sinBajo ? c.ponerBajo : null,
            ),
          ),
          FilledButton.tonal(
            key: const Key('ensayo-sin-bajo'),
            onPressed: puede ? c.alternarSinBajo : null,
            style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
            child: Text(sinBajo ? 'Con bajo' : 'Sin bajo'),
          ),
        ]),
        _Nota(puede
            ? 'El bajo se baja quitando los graves (40–130 Hz): el bombo también baja un poco.'
            : 'Con este motor de sonido no se pueden bajar partes.'),
        const SizedBox(height: Esp.m),
        for (final parte in const ['voz', 'bateria', 'resto'])
          Padding(
            padding: const EdgeInsets.only(bottom: Esp.xs),
            child: Row(children: [
              SizedBox(width: 72, child: Text(nombresPartes[parte]!, style: const TextStyle(color: C.texto3))),
              const Expanded(child: Slider(value: 1, onChanged: null)),
              const Icon(Icons.desktop_windows_rounded, size: 18, color: C.texto3),
            ]),
          ),
        Container(
          key: const Key('ensayo-aviso-pc'),
          width: double.infinity,
          padding: const EdgeInsets.all(Esp.m),
          decoration: BoxDecoration(color: C.superficie2, borderRadius: BorderRadius.circular(12)),
          child: const Text(
            'Quitar la voz o la batería y escuchar cada parte sola es una función de Caudal para PC: '
            'allí la canción se separa en 4 partes (Voz, Batería, Bajo y Resto). '
            'El teléfono no tiene los filtros para mezclarlas.',
            style: TextStyle(color: C.texto2, fontSize: 13),
          ),
        ),
      ],
    );
  }
}

/// La forma de onda (o una línea de tiempo) con el tramo A–B: tocar busca, arrastrar marca un tramo y arrastrar
/// cerca de A o de B mueve ese punto.
class _Onda extends StatefulWidget {
  const _Onda({required this.c, required this.picos});
  final ControlEnsayo c;
  final List<double>? picos;

  @override
  State<_Onda> createState() => _OndaState();
}

class _OndaState extends State<_Onda> {
  String? _moviendo; // 'a', 'b' o 'nuevo'
  double? _desde, _hasta;

  double _segundos(double x, double ancho) {
    final d = widget.c.bucle.duracion;
    return d <= 0 || ancho <= 0 ? 0 : (x / ancho).clamp(0.0, 1.0) * d;
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    return LayoutBuilder(builder: (context, caja) {
      final ancho = caja.maxWidth;
      double xDe(double s) => c.bucle.duracion <= 0 ? 0 : s / c.bucle.duracion * ancho;
      return Semantics(
        label: 'Forma de onda: toca para ir a ese punto, arrastra para marcar el tramo A–B',
        child: GestureDetector(
          key: const Key('ensayo-onda'),
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down, // el tramo empieza donde se apoyó el dedo
          onTapUp: (d) => c.irA(_segundos(d.localPosition.dx, ancho)),
          onHorizontalDragStart: (d) {
            final x = d.localPosition.dx;
            final b = c.bucle;
            if (b.a != null && (xDe(b.a!) - x).abs() < 18) {
              _moviendo = 'a';
            } else if (b.b != null && (xDe(b.b!) - x).abs() < 18) {
              _moviendo = 'b';
            } else {
              _moviendo = 'nuevo';
              _desde = _segundos(x, ancho);
            }
            _hasta = _segundos(x, ancho);
          },
          onHorizontalDragUpdate: (d) => setState(() => _hasta = _segundos(d.localPosition.dx, ancho)),
          onHorizontalDragEnd: (_) {
            final h = _hasta;
            final b = c.bucle;
            if (h != null) {
              if (_moviendo == 'nuevo' && _desde != null) {
                c.ponerTramo(_desde!, h);
              } else if (_moviendo == 'a' && b.b != null) {
                c.ponerTramo(h, b.b!);
              } else if (_moviendo == 'b' && b.a != null) {
                c.ponerTramo(b.a!, h);
              }
            }
            setState(() => _moviendo = _desde = _hasta = null);
          },
          child: SizedBox(
            height: 96,
            child: ValueListenableBuilder<Duration>(
              valueListenable: c.r.posicion,
              builder: (_, pos, _) {
                var a = c.bucle.a, b = c.bucle.b;
                if (_moviendo == 'nuevo' && _desde != null && _hasta != null) {
                  a = min(_desde!, _hasta!);
                  b = max(_desde!, _hasta!);
                } else if (_moviendo == 'a' && _hasta != null) {
                  a = _hasta;
                } else if (_moviendo == 'b' && _hasta != null) {
                  b = _hasta;
                }
                final p = c.pulso;
                return CustomPaint(
                  painter: _PintorOnda(
                    picos: widget.picos,
                    duracion: c.bucle.duracion,
                    pos: pos.inMilliseconds / 1000,
                    a: a,
                    b: b,
                    activo: c.repetir,
                    bpm: p?.$1,
                    fase: p?.$2 ?? 0,
                    acento: C.acento,
                    fondo: C.superficie,
                    tenue: C.superficie3,
                  ),
                );
              },
            ),
          ),
        ),
      );
    });
  }
}

class _PintorOnda extends CustomPainter {
  _PintorOnda({
    required this.picos,
    required this.duracion,
    required this.pos,
    required this.a,
    required this.b,
    required this.activo,
    required this.bpm,
    required this.fase,
    required this.acento,
    required this.fondo,
    required this.tenue,
  });

  final List<double>? picos;
  final double duracion, pos, fase;
  final double? a, b, bpm;
  final bool activo;
  final Color acento, fondo, tenue;

  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(12));
    canvas.drawRRect(r, Paint()..color = fondo);
    canvas.save();
    canvas.clipRRect(r);
    double x(double s) => duracion <= 0 ? 0 : s / duracion * size.width;
    if (a != null && b != null) {
      canvas.drawRect(Rect.fromLTRB(x(a!), 0, x(b!), size.height),
          Paint()..color = acento.withValues(alpha: activo ? 0.18 : 0.08));
    }
    // tiempos del compás (si el BPM se conoce y caben)
    final p = bpm;
    if (p != null && duracion > 0 && size.width / (duracion * p / 60) >= 4) {
      final linea = Paint()
        ..color = tenue
        ..strokeWidth = 1;
      for (final t in tiemposEntre(0, duracion, p, fase)) {
        canvas.drawLine(Offset(x(t), size.height - 8), Offset(x(t), size.height), linea);
      }
    }
    final medio = size.height / 2;
    final pc = picos;
    if (pc != null && pc.isNotEmpty) {
      final hecho = Paint()..color = acento.withValues(alpha: 0.9);
      final falta = Paint()..color = tenue;
      final ancho = size.width / pc.length;
      for (var i = 0; i < pc.length; i++) {
        final xi = i * ancho;
        final h = max(1.0, pc[i] * (medio - 6));
        canvas.drawRect(Rect.fromLTRB(xi, medio - h, xi + max(1.0, ancho - 0.5), medio + h), x(pos) >= xi ? hecho : falta);
      }
    } else {
      canvas.drawRect(Rect.fromLTRB(0, medio - 2, size.width, medio + 2), Paint()..color = tenue);
      canvas.drawRect(Rect.fromLTRB(0, medio - 2, x(pos), medio + 2), Paint()..color = acento);
    }
    final marca = Paint()
      ..color = acento
      ..strokeWidth = 2;
    for (final (s, letra) in [(a, 'A'), (b, 'B')]) {
      if (s == null) continue;
      canvas.drawLine(Offset(x(s), 0), Offset(x(s), size.height), marca);
      final tp = TextPainter(
          text: TextSpan(text: letra, style: TextStyle(color: acento, fontSize: 12, fontWeight: FontWeight.w800)),
          textDirection: TextDirection.ltr)
        ..layout();
      tp.paint(canvas, Offset((x(s) + 3).clamp(0, size.width - tp.width), 2));
    }
    canvas.drawLine(Offset(x(pos), 0), Offset(x(pos), size.height), Paint()
      ..color = C.texto
      ..strokeWidth = 2);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PintorOnda o) =>
      o.picos != picos || o.pos != pos || o.a != a || o.b != b || o.activo != activo || o.duracion != duracion || o.bpm != bpm;
}
