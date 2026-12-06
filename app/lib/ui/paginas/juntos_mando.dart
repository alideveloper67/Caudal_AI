import 'dart:async';

import 'package:flutter/material.dart';

import '../../nucleo/catalogo.dart';
import '../../nucleo/coleccion.dart';
import '../../nucleo/juntos.dart';
import '../comunes.dart';
import '../servicios.dart';
import '../tema.dart';
import '../../nucleo/duracion_segura.dart';

/// El mando de la sala de «Escuchar juntos»: anterior, pausa, siguiente, la barra
/// y «Elegir canción». Lo usa cualquiera de la sala (si el anfitrión no puso «Solo
/// yo»): el anfitrión lo hace en su reproductor y los demás se lo piden.
class MandoSala extends StatelessWidget {
  const MandoSala({super.key, required this.sala});
  final SalaJuntos sala;

  Future<void> _hacer(BuildContext context, String accion, {Json? pista, Duration? pos}) async {
    final no = await sala.cambiar(accion, pista: pista, pos: pos);
    if (no != null && context.mounted) Caudal.leer(context).avisar(no);
  }

  @override
  Widget build(BuildContext context) {
    final puede = sala.puedoCambiar;
    final hay = sala.pistaSala != null;
    final r = Caudal.of(context).reproductor;
    final dur = (segundosDe(sala.pistaSala?['duracion'])) * 1000;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (hay && dur > 0)
        ValueListenableBuilder<Duration>(
          valueListenable: r.posicion,
          builder: (_, p, _) => _Barra(
            posicion: p.inMilliseconds.clamp(0, dur),
            duracion: dur,
            activa: puede,
            alSoltar: (ms) => _hacer(context, 'ir', pos: Duration(milliseconds: ms)),
          ),
        ),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        IconButton(
          tooltip: 'Anterior',
          iconSize: 30,
          onPressed: puede && hay ? () => _hacer(context, 'anterior') : null,
          icon: const Icon(Icons.skip_previous_rounded),
        ),
        const SizedBox(width: 10),
        IconButton.filled(
          tooltip: sala.salaSuena ? 'Pausar para todos' : 'Seguir para todos',
          iconSize: 34,
          style: IconButton.styleFrom(backgroundColor: C.acento, foregroundColor: C.acentoTexto),
          onPressed: puede && hay ? () => _hacer(context, sala.salaSuena ? 'pausa' : 'seguir') : null,
          icon: Icon(sala.salaSuena ? Icons.pause_rounded : Icons.play_arrow_rounded),
        ),
        const SizedBox(width: 10),
        IconButton(
          tooltip: 'Siguiente',
          iconSize: 30,
          onPressed: puede && hay ? () => _hacer(context, 'siguiente') : null,
          icon: const Icon(Icons.skip_next_rounded),
        ),
      ]),
      const SizedBox(height: 6),
      FilledButton.tonalIcon(
        onPressed: puede ? () => elegirCancionSala(context, sala) : null,
        icon: const Icon(Icons.queue_music_rounded),
        label: const Text('Elegir canción'),
      ),
      const SizedBox(height: 6),
      if (sala.esperandoCambio)
        const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
          SizedBox(width: 8),
          Text('Enviando tu cambio…', style: estiloDetalle),
        ])
      else if (!puede)
        Text('Ahora solo ${sala.anfitrion?.nombre ?? 'quien pone la música'} cambia la canción.',
            textAlign: TextAlign.center, style: estiloDetalle)
      else if (!sala.soyAnfitrion)
        const Text('Lo que cambies lo oyen todos.', textAlign: TextAlign.center, style: estiloDetalle),
      if (sala.soyAnfitrion) ...[
        const SizedBox(height: 4),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: sala.todosPueden,
          onChanged: sala.fijarTodosPueden,
          title: const Text('Todos pueden cambiar la canción',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
          subtitle: Text(sala.todosPueden ? 'Cualquiera de la sala elige, pausa o salta.' : 'Solo tú eliges qué suena.',
              style: estiloSecundario),
        ),
      ],
    ]);
  }
}

/// La barra de la canción: se mueve sola y al soltarla lleva a todos a ese punto.
class _Barra extends StatefulWidget {
  const _Barra({required this.posicion, required this.duracion, required this.activa, required this.alSoltar});
  final int posicion;
  final int duracion;
  final bool activa;
  final void Function(int ms) alSoltar;

  @override
  State<_Barra> createState() => _BarraState();
}

class _BarraState extends State<_Barra> {
  double? _arrastre;

  String _mmss(int ms) {
    final s = ms ~/ 1000;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final v = _arrastre ?? widget.posicion.toDouble();
    return Row(children: [
      SizedBox(width: 40, child: Text(_mmss(v.round()), style: estiloDetalle)),
      Expanded(
        child: SliderTheme(
          data: SliderTheme.of(context).copyWith(trackHeight: 3, thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6)),
          child: Slider(
            value: v.clamp(0, widget.duracion.toDouble()),
            max: widget.duracion.toDouble(),
            activeColor: C.acento,
            inactiveColor: C.superficie3,
            onChanged: widget.activa ? (x) => setState(() => _arrastre = x) : null,
            onChangeEnd: widget.activa
                ? (x) {
                    setState(() => _arrastre = null);
                    widget.alSoltar(x.round());
                  }
                : null,
          ),
        ),
      ),
      SizedBox(width: 40, child: Text(_mmss(widget.duracion), textAlign: TextAlign.right, style: estiloDetalle)),
    ]);
  }
}

/// Buscar una canción y ponerla en la sala (la misma búsqueda de la pestaña Buscar).
Future<void> elegirCancionSala(BuildContext context, SalaJuntos sala) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: C.panel,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _ElegirCancion(sala: sala),
    );

class _ElegirCancion extends StatefulWidget {
  const _ElegirCancion({required this.sala});
  final SalaJuntos sala;

  @override
  State<_ElegirCancion> createState() => _ElegirCancionState();
}

class _ElegirCancionState extends State<_ElegirCancion> {
  final _campo = TextEditingController();
  Timer? _espera;
  List<Json> _resultados = const [];
  bool _buscando = false;
  String? _error;
  int _peticion = 0;

  @override
  void dispose() {
    _espera?.cancel();
    _campo.dispose();
    super.dispose();
  }

  void _alEscribir(String t) {
    _espera?.cancel();
    _espera = Timer(const Duration(milliseconds: 450), () => _buscar(t));
  }

  Future<void> _buscar(String texto) async {
    final t = texto.trim();
    final n = ++_peticion;
    if (t.isEmpty) {
      setState(() {
        _resultados = const [];
        _buscando = false;
        _error = null;
      });
      return;
    }
    setState(() {
      _buscando = true;
      _error = null;
    });
    try {
      final r = [
        for (final e in await Catalogo.buscar(t, filtro: 'canciones', limite: 25))
          if ('${e['video_id'] ?? ''}'.isNotEmpty) Map<String, dynamic>.from(e),
      ];
      if (!mounted || n != _peticion) return;
      setState(() {
        _resultados = r;
        _buscando = false;
      });
    } catch (_) {
      if (!mounted || n != _peticion) return;
      setState(() {
        _buscando = false;
        _error = 'No se pudo buscar. Revisa tu conexión a internet.';
      });
    }
  }

  Future<void> _elegir(Json p) async {
    final s = Caudal.leer(context);
    final no = await widget.sala.cambiar('pista', pista: p);
    if (!mounted) return;
    Navigator.of(context).pop();
    s.avisar(no ?? (widget.sala.soyAnfitrion ? 'Suena «${p['titulo'] ?? ''}»' : 'Pediste «${p['titulo'] ?? ''}»'));
  }

  @override
  Widget build(BuildContext context) {
    final alto = MediaQuery.sizeOf(context).height * 0.82;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: alto,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SizedBox(height: 10),
          Center(
            child: Container(width: 40, height: 4,
                decoration: BoxDecoration(color: C.superficie3, borderRadius: BorderRadius.circular(2))),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 14, 20, 4),
            child: Text('Elegir canción', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 20),
            child: Text('Sonará para todos los de la sala.', style: estiloSecundario),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              controller: _campo,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onChanged: _alEscribir,
              onSubmitted: _buscar,
              decoration: InputDecoration(
                hintText: 'Canción o artista',
                prefixIcon: const Icon(Icons.search_rounded),
                filled: true,
                fillColor: C.superficie2,
                isDense: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
              ),
            ),
          ),
          if (_buscando) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: _error != null
                ? Center(child: Padding(padding: const EdgeInsets.all(24),
                    child: Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: C.error))))
                : _resultados.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(_campo.text.trim().isEmpty ? 'Escribe qué quieres oír.' : (_buscando ? '' : 'Sin resultados.'),
                              textAlign: TextAlign.center, style: estiloSecundario),
                        ),
                      )
                    : ListView.builder(
                        itemCount: _resultados.length,
                        itemBuilder: (_, i) => FilaPista(
                          pista: _resultados[i],
                          seleccionable: false,
                          alPulsar: () => _elegir(_resultados[i]),
                          alMantener: () => _elegir(_resultados[i]),
                        ),
                      ),
          ),
        ]),
      ),
    );
  }
}
