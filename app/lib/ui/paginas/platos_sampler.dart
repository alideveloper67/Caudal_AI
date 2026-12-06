// El sampler de los Platos (en el centro de la mesa): 8 pads, «Al compás», su volumen y la hoja para
// poner un sonido propio (grabado o de un archivo). La lógica y la síntesis están en sampler_dj.dart.
// Parte de platos_pagina.dart.

part of 'platos_pagina.dart';

List<Float32List> _sintetizarTodos(Object? _) => [for (final s in sonidosFabrica) s.crear()];

/// Los 8 sonidos de fábrica, sintetizados en otro hilo (tarda unas décimas: no traba la pantalla).
Future<List<Float32List>> _sintetizarFabrica() => compute(_sintetizarTodos, null);

const _iconosSampler = [
  Icons.campaign_rounded,
  Icons.record_voice_over_rounded,
  Icons.fast_rewind_rounded,
  Icons.flash_on_rounded,
  Icons.back_hand_rounded,
  Icons.notifications_active_rounded,
  Icons.blur_circular_rounded,
  Icons.album_rounded,
];

const _coloresSampler = [
  Color(0xFFFFB020), Color(0xFFFF5FC8), Color(0xFF2BD9D9), Color(0xFFA36BFF),
  Color(0xFF3DDC84), Color(0xFFFF4D5E), Color(0xFFFF8A2B), Color(0xFF4D8BFF),
];

/// Lo que la pantalla sabe del sampler.
class _EstadoSampler {
  static const claveAjustes = 'platos_sampler';

  SamplerPlatos? motor;
  List<SonidoPad> pads = [];
  bool preparando = false;
  String? fallo;
  bool alCompas = false;
  double volumen = 0.85;

  /// Los sonidos propios por pad: (nombre, archivo WAV), o null = el de fábrica.
  final List<(String, String)?> propios = List.filled(padsSampler, null);

  /// id → WAV de cada sonido (para que el render del set los mezcle).
  Map<String, String> archivos = {};

  // el destello del pad que suena
  final Map<int, int> _destellos = {};
  bool brilla(int i) => _destellos.containsKey(i);

  void destello(int i, double espera, VoidCallback repintar) {
    final marca = DateTime.now().microsecondsSinceEpoch;
    Timer(Duration(milliseconds: (espera * 1000).round()), () {
      _destellos[i] = marca;
      repintar();
      Timer(const Duration(milliseconds: 180), () {
        if (_destellos[i] == marca) _destellos.remove(i);
        repintar();
      });
    });
  }

  void leerAjustes(Object? d) {
    if (d is! Map) return;
    alCompas = d['al_compas'] == true;
    if (d['volumen'] is num) volumen = (d['volumen'] as num).toDouble().clamp(0.0, 1.0);
    final l = d['propios'];
    if (l is List) {
      for (var i = 0; i < padsSampler && i < l.length; i++) {
        final x = l[i];
        propios[i] = x is Map && x['archivo'] is String ? ('${x['nombre'] ?? 'Mi sonido'}', x['archivo'] as String) : null;
      }
    }
  }

  Map<String, Object?> ajustes() => {
        'al_compas': alCompas,
        'volumen': volumen,
        'propios': [for (final p in propios) p == null ? null : {'nombre': p.$1, 'archivo': p.$2}],
      };

  void cerrar() {
    final m = motor;
    motor = null;
    if (m != null) unawaited(m.cerrar());
  }
}

class _PanelSampler extends StatelessWidget {
  const _PanelSampler({
    required this.estado,
    required this.alTocar,
    required this.alEditar,
    required this.alCompas,
    required this.alVolumen,
    required this.alReintentar,
  });
  final _EstadoSampler estado;
  final ValueChanged<int> alTocar;
  final ValueChanged<int> alEditar;
  final VoidCallback alCompas;
  final ValueChanged<double> alVolumen;
  final Future<void> Function({bool forzar}) alReintentar;

  @override
  Widget build(BuildContext context) {
    final e = estado;
    if (e.fallo != null) {
      return SizedBox(
        height: 132,
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Text(e.fallo!, textAlign: TextAlign.center, style: estiloSecundario),
          const SizedBox(height: 6),
          TextButton(onPressed: () => alReintentar(forzar: true), child: const Text('Reintentar')),
        ]),
      );
    }
    final listo = e.motor?.listo == true && e.pads.length == padsSampler;
    Widget fila(int desde) => Expanded(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var i = desde; i < desde + 4; i++) ...[
              if (i > desde) const SizedBox(width: 4),
              Expanded(child: _PadSampler(estado: e, i: i, listo: listo, alTocar: alTocar, alEditar: alEditar)),
            ],
          ]),
        );
    return SizedBox(
      height: 132,
      child: Column(children: [
        Expanded(child: Column(children: [fila(0), const SizedBox(height: 4), fila(4)])),
        const SizedBox(height: 4),
        SizedBox(
          height: 32,
          child: Row(children: [
            Semantics(
              button: true,
              toggled: e.alCompas,
              label: 'Al compás: los sonidos esperan al siguiente golpe de lo que suena',
              excludeSemantics: true,
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: alCompas,
                child: Container(
                  constraints: const BoxConstraints(minWidth: 44, minHeight: 32),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: e.alCompas ? C.acento : C.superficie2,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: e.alCompas ? C.acento : C.borde),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.timer_rounded, size: 15, color: e.alCompas ? C.acentoTexto : C.texto2),
                    const SizedBox(width: 4),
                    Text('Al compás',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: e.alCompas ? C.acentoTexto : C.texto2)),
                  ]),
                ),
              ),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.volume_up_rounded, size: 16, color: C.texto3),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  activeTrackColor: C.acento,
                  inactiveTrackColor: C.superficie3,
                  thumbColor: Colors.white,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
                ),
                child: Semantics(
                  label: 'Volumen del sampler',
                  child: Slider(value: e.volumen, onChanged: alVolumen),
                ),
              ),
            ),
          ]),
        ),
      ]),
    );
  }
}

class _PadSampler extends StatelessWidget {
  const _PadSampler({required this.estado, required this.i, required this.listo, required this.alTocar, required this.alEditar});
  final _EstadoSampler estado;
  final int i;
  final bool listo;
  final ValueChanged<int> alTocar;
  final ValueChanged<int> alEditar;

  @override
  Widget build(BuildContext context) {
    final color = _coloresSampler[i];
    final pad = i < estado.pads.length ? estado.pads[i] : null;
    final brilla = estado.brilla(i);
    final nombre = pad?.nombre ?? sonidosFabrica[i].nombre;
    return Semantics(
      button: true,
      enabled: listo,
      label: 'Sonido $nombre. Toca para que suene; mantén para cambiarlo',
      excludeSemantics: true,
      child: Listener(
        // al bajar el dedo, no al soltarlo: un sampler tiene que responder ya
        onPointerDown: listo ? (_) => alTocar(i) : null,
        child: GestureDetector(
          onLongPress: () => alEditar(i),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 90),
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              color: brilla ? color : Color.alphaBlend(color.withValues(alpha: 0.13), C.superficie2),
              border: Border.all(color: color.withValues(alpha: brilla ? 1 : 0.55), width: 1.3),
              boxShadow: brilla ? [BoxShadow(color: color.withValues(alpha: 0.6), blurRadius: 14)] : null,
            ),
            child: Opacity(
              opacity: listo ? 1 : 0.45,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    if (!listo && estado.preparando)
                      SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: color))
                    else
                      Icon(pad?.propio == true ? Icons.mic_rounded : _iconosSampler[i], size: 18,
                          color: brilla ? Colors.black87 : color),
                    const SizedBox(height: 2),
                    Text(nombre,
                        maxLines: 1,
                        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, height: 1.1,
                            color: brilla ? Colors.black87 : C.texto)),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Lo que se decidió en la hoja de un sonido: [audio] nuevo (con su [nombre]) o null = volver al de fábrica.
class _CambioSonido {
  const _CambioSonido({this.audio, this.nombre = ''});
  final Float32List? audio;
  final String nombre;
}

/// Cambiar el sonido de un pad: grabarlo manteniendo el botón, elegir un archivo o volver al de fábrica.
class _HojaSonido extends StatefulWidget {
  const _HojaSonido({required this.pad, required this.actual, required this.propio, required this.grabador, required this.alProbar});
  final int pad;
  final SonidoPad? actual;
  final bool propio;
  final Grabador Function() grabador;
  final VoidCallback alProbar;

  @override
  State<_HojaSonido> createState() => _HojaSonidoState();
}

class _HojaSonidoState extends State<_HojaSonido> {
  Grabador? _grabador;
  bool _grabando = false;
  bool _trabajando = false;
  String? _fallo;
  Timer? _tope, _tic;
  DateTime? _desde;

  @override
  void dispose() {
    _tope?.cancel();
    _tic?.cancel();
    final g = _grabador;
    if (g != null) unawaited(g.soltar().catchError((_) {}));
    super.dispose();
  }

  Future<void> _empezar() async {
    if (_grabando || _trabajando) return;
    final g = _grabador ??= widget.grabador();
    setState(() => _fallo = null);
    try {
      if (!await g.permiso()) {
        if (mounted) setState(() => _fallo = 'Caudal necesita el micrófono para grabar tu sonido. Dale permiso en los ajustes del teléfono.');
        return;
      }
      await g.empezar();
      HapticFeedback.mediumImpact();
      if (!mounted) return;
      setState(() {
        _grabando = true;
        _desde = DateTime.now();
      });
      // como mucho unos segundos (luego se recorta a 4 s de sonido)
      _tope = Timer(const Duration(seconds: 6), _parar);
      _tic = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (mounted) setState(() {});
      });
    } catch (_) {
      if (mounted) setState(() => _fallo = 'No se pudo usar el micrófono.');
    }
  }

  Future<void> _parar() async {
    _tope?.cancel();
    _tic?.cancel();
    if (!_grabando) return;
    final g = _grabador!;
    setState(() {
      _grabando = false;
      _trabajando = true;
    });
    try {
      final r = await g.parar();
      final w = r == null ? null : leerWav(r.$1);
      final limpio = w == null ? null : limpiarPropio(w.$1, w.$2);
      if (!mounted) return;
      if (limpio == null) {
        setState(() => _fallo = 'No se oyó nada: acerca el teléfono y mantén el botón mientras haces el sonido.');
        return;
      }
      Navigator.pop(context, _CambioSonido(audio: limpio, nombre: 'Mi sonido ${widget.pad + 1}'));
    } catch (_) {
      if (mounted) setState(() => _fallo = 'No se pudo grabar. Inténtalo otra vez.');
    } finally {
      if (mounted) setState(() => _trabajando = false);
    }
  }

  /// Un archivo del teléfono: se decodifica con ffmpeg a mono (los primeros 30 s) y se recorta.
  Future<void> _elegirArchivo() async {
    setState(() {
      _fallo = null;
      _trabajando = true;
    });
    File? tmp;
    try {
      final r = await FilePicker.pickFiles(type: FileType.audio);
      final ruta = r?.files.single.path;
      if (ruta == null) return;
      tmp = File('${(await getTemporaryDirectory()).path}/sampler_${DateTime.now().millisecondsSinceEpoch}.raw');
      final sesion = await FFmpegKit.executeWithArguments(
          ['-y', '-v', 'error', '-t', '30', '-i', ruta, '-vn', '-ac', '1', '-ar', '$hzSampler', '-f', 's16le', tmp.path]);
      if (!ReturnCode.isSuccess(await sesion.getReturnCode())) throw StateError('ffmpeg');
      final bytes = await tmp.readAsBytes();
      final d = ByteData.sublistView(bytes);
      final x = Float32List(bytes.length ~/ 2);
      for (var i = 0; i < x.length; i++) {
        x[i] = d.getInt16(i * 2, Endian.little) / 32768.0;
      }
      final limpio = limpiarPropio(x, hzSampler);
      if (!mounted) return;
      if (limpio == null) {
        setState(() => _fallo = 'Ese archivo no tiene nada que se oiga.');
        return;
      }
      final nombre = ruta.split(RegExp(r'[\\/]')).last.replaceFirst(RegExp(r'\.[^.]+$'), '');
      Navigator.pop(context, _CambioSonido(audio: limpio, nombre: nombre.length > 18 ? nombre.substring(0, 18) : nombre));
    } catch (_) {
      if (mounted) setState(() => _fallo = 'No se pudo leer ese archivo. Prueba con otro (MP3, M4A, WAV…).');
    } finally {
      try {
        await tmp?.delete();
      } catch (_) {}
      if (mounted) setState(() => _trabajando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = _coloresSampler[widget.pad];
    final nombre = widget.actual?.nombre ?? sonidosFabrica[widget.pad].nombre;
    final segundos = _desde == null ? 0 : DateTime.now().difference(_desde!).inMilliseconds / 1000;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Pad ${widget.pad + 1} del sampler', style: estiloTituloSeccion),
          const SizedBox(height: 4),
          Text('Ahora suena «$nombre»${widget.propio ? ' (tuyo)' : ''}.', style: estiloSecundario),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: widget.alProbar,
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46), shape: const StadiumBorder()),
            icon: const Icon(Icons.play_arrow_rounded),
            label: const Text('Escuchar'),
          ),
          const SizedBox(height: 14),
          // mantener para grabar
          Semantics(
            button: true,
            label: 'Mantén pulsado para grabar tu sonido con el micrófono',
            child: GestureDetector(
              onLongPressStart: (_) => unawaited(_empezar()),
              onLongPressEnd: (_) => unawaited(_parar()),
              onLongPressCancel: () => unawaited(_parar()),
              child: AnimatedContainer(
                duration: Mov.rapido,
                height: 64,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: _grabando ? C.error : Color.alphaBlend(color.withValues(alpha: 0.16), C.superficie2),
                  borderRadius: BorderRadius.circular(32),
                  border: Border.all(color: _grabando ? C.error : color),
                ),
                child: _trabajando
                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4))
                    : Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(_grabando ? Icons.mic_rounded : Icons.mic_none_rounded, color: _grabando ? Colors.white : color),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                              _grabando
                                  ? 'Grabando ${segundos.toStringAsFixed(0)} s: suelta para terminar'
                                  : 'Mantén para grabar tu sonido',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontWeight: FontWeight.w800, color: _grabando ? Colors.white : C.texto)),
                        ),
                      ]),
              ),
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _trabajando || _grabando ? null : _elegirArchivo,
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46), shape: const StadiumBorder()),
            icon: const Icon(Icons.folder_open_rounded),
            label: const Text('Elegir un archivo'),
          ),
          if (widget.propio) ...[
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: () => Navigator.pop(context, const _CambioSonido()),
              style: TextButton.styleFrom(minimumSize: const Size.fromHeight(44)),
              icon: const Icon(Icons.restore_rounded),
              label: Text('Volver a «${sonidosFabrica[widget.pad].nombre}»'),
            ),
          ],
          const SizedBox(height: 6),
          Text('Se guardan hasta ${maxPropio.round()} s, sin el silencio del principio y del final, y al mismo volumen que los demás.',
              style: estiloDetalle),
          if (_fallo != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_fallo!, style: const TextStyle(color: C.error, fontSize: 13)),
            ),
        ]),
      ),
    );
  }
}
