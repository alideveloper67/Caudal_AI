import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:gal/gal.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../nucleo/letra_video.dart' show VideoCancelado;
import '../../nucleo/mezcla_dj.dart' show PerfilMezcla;
import '../../nucleo/mixes.dart';
import '../../nucleo/premium_letras.dart';
import '../../nucleo/resumen_anual.dart';
import '../../nucleo/resumen_comunidad.dart';
import '../../nucleo/resumen_video.dart';
import '../servicios.dart';
import 'donar.dart';
import 'resumen_anual_capitulos.dart';

/// «Tu año en Caudal» como una historia: capítulos que avanzan solos (barras arriba, como en las
/// historias), se tocan para pasar o volver y se mantienen pulsados para pausar. Todos ven la edición
/// completa; los donadores, además, seis capítulos más, un acabado dorado discreto y el video.
/// Todo sale de las escuchas guardadas en el teléfono (funciona sin conexión); «El año de Caudal»
/// solo aparece si la nube lo tiene y hay sesión.
class ResumenAnualPagina extends StatefulWidget {
  const ResumenAnualPagina({super.key, this.historial, this.ahora, this.donador, this.llamadaComunidad, this.region});

  /// Para pruebas: si se da, no se lee la colección.
  final List<Escucha>? historial;
  final DateTime? ahora;

  /// Para pruebas: fuerza ser (o no) donador.
  final bool? donador;

  /// Para pruebas: lo que contesta la nube en «El año de Caudal».
  final LlamadaNube? llamadaComunidad;

  /// Para pruebas: el país (si no, el de Ajustes).
  final String? region;

  static Future<void> abrir(BuildContext context) =>
      Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(builder: (_) => const ResumenAnualPagina()));

  @override
  State<ResumenAnualPagina> createState() => _ResumenAnualPaginaState();
}

class _ResumenAnualPaginaState extends State<ResumenAnualPagina> with SingleTickerProviderStateMixin {
  /// Lo que dura cada capítulo y lo que tarda en entrar su contenido.
  static const duracion = Duration(seconds: 6);
  static const _entradaFraccion = 0.2;

  late final AnimationController _reloj = AnimationController(vsync: this, duration: duracion)
    ..addListener(() => setState(() {}))
    ..addStatusListener(_alTerminar);
  ResumenAnual? _r;
  String? _error;
  int _i = 0;
  bool _ocupado = false;
  bool _quieto = false;
  ComunidadAnual? _comunidad;
  bool? _compartir;
  LlamadaNube? _llamada;
  double? _videoProgreso;
  bool _cancelarVideo = false;

  DateTime get _hoy => widget.ahora ?? DateTime.now();
  bool get _donador => widget.donador ?? esPremiumLetras();
  List<String> get _capitulos => capitulosDe(_r, donador: _donador, comunidad: _comunidad != null);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _cargar());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final quieto = MediaQuery.disableAnimationsOf(context);
    if (quieto != _quieto) {
      _quieto = quieto;
      if (quieto) {
        _reloj.stop();
        _reloj.value = 1;
      }
    }
  }

  @override
  void dispose() {
    _reloj.dispose();
    super.dispose();
  }

  Future<void> _cargar() async {
    try {
      final anio = anioDelResumen(_hoy);
      final s = widget.historial == null ? Caudal.leer(context) : null;
      final h = widget.historial ?? await Historial.leer(s!.coleccion, desde: DateTime(anio - 1));
      final region = widget.region ?? s?.ajustes.texto('region') ?? regionPorDefecto;
      if (!mounted) return;
      setState(() => _r = ResumenAnual.calcular(h, anio: anio, ahora: _hoy, region: region));
      _empezar();
      _llamada = widget.llamadaComunidad ?? (s == null ? null : llamadaDeSesion(s.cuenta.sesion));
      unawaited(_leerComunidad());
    } catch (e) {
      if (mounted) setState(() => _error = 'No se pudo leer tu historial. Vuelve a intentarlo en un momento.');
    }
  }

  Future<void> _leerComunidad() async {
    final r = _r;
    if (r == null || !r.suficiente || _llamada == null) return;
    final eleccion = await eligioCompartir();
    final com = await leerComunidad(_llamada, r, compartir: eleccion == true);
    if (!mounted || com == null) return;
    final actual = _capitulos.isEmpty ? null : _capitulos[_i];
    setState(() {
      _compartir = eleccion;
      _comunidad = com;
      // el capítulo nuevo entra antes del que se ve: se sigue en el mismo
      if (actual != null) _i = _capitulos.indexOf(actual).clamp(0, _capitulos.length - 1);
    });
  }

  Future<void> _sumar(bool si) async {
    await guardarEleccion(si);
    if (!mounted) return;
    setState(() => _compartir = si);
    if (!si || _r == null) return;
    final com = await leerComunidad(_llamada, _r!, compartir: true);
    if (mounted && com != null) setState(() => _comunidad = com);
  }

  // ---- la historia

  void _empezar() {
    if (_quieto) {
      _reloj.value = 1;
    } else {
      _reloj.forward(from: 0);
    }
  }

  void _alTerminar(AnimationStatus s) {
    if (s == AnimationStatus.completed && !_quieto && _i < _capitulos.length - 1) _ir(_i + 1);
  }

  void _ir(int i) {
    final n = _capitulos.length;
    if (n == 0) return;
    setState(() => _i = i.clamp(0, n - 1));
    _empezar();
  }

  void _pausar() => _reloj.stop();

  void _seguir() {
    if (!_quieto && _reloj.value < 1) _reloj.forward();
  }

  double get _entrada => _quieto ? 1 : (_reloj.value / _entradaFraccion).clamp(0.0, 1.0);

  // ---- exportar

  void _aviso(String t) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t)));

  TarjetaAnual _tarjeta(String capitulo, double alto) => TarjetaAnual(
        capitulo: capitulo,
        r: _r!,
        alto: alto,
        donador: _donador,
        comunidad: _comunidad,
        compartir: _compartir,
      );

  /// La tarjeta dibujada fuera de la pantalla como PNG (x3: 1080 de ancho).
  Future<Uint8List> _png(String capitulo, double alto) async {
    final llave = GlobalKey();
    final entrada = OverlayEntry(
      builder: (_) => Positioned(
        left: -5000,
        top: 0,
        width: anchoLienzo,
        height: alto,
        child: RepaintBoundary(key: llave, child: Material(type: MaterialType.transparency, child: _tarjeta(capitulo, alto))),
      ),
    );
    Overlay.of(context, rootOverlay: true).insert(entrada);
    try {
      await Future<void>.delayed(const Duration(milliseconds: 250)); // que carguen las portadas
      await WidgetsBinding.instance.endOfFrame;
      final ro = llave.currentContext?.findRenderObject();
      if (ro is! RenderRepaintBoundary) throw StateError('la tarjeta aún no se pintó');
      return await pngDeTarjeta(ro);
    } finally {
      entrada.remove();
    }
  }

  Future<void> _trabajo(Future<void> Function() accion, String fallo) async {
    if (_ocupado || _r == null) return;
    setState(() => _ocupado = true);
    _pausar();
    try {
      await accion();
    } catch (e) {
      if (mounted) _aviso('$fallo. Vuelve a intentarlo.');
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Future<XFile> _archivo(Uint8List bytes, String nombre, String tipo) async {
    if (kIsWeb) return XFile.fromData(bytes, mimeType: tipo, name: nombre);
    final f = File(p.join((await getTemporaryDirectory()).path, nombre));
    await f.writeAsBytes(bytes, flush: true);
    return XFile(f.path, mimeType: tipo);
  }

  Future<void> _compartirImagen({required bool cuadrada}) => _trabajo(() async {
        final cap = _capitulos[_i];
        final bytes = await _png(cap, cuadrada ? altoCuadrada : altoHistoria);
        final nombre = 'caudal_mi_anio_${cuadrada ? 'cuadrada' : 'historia'}_${DateTime.now().millisecondsSinceEpoch}.png';
        await SharePlus.instance
            .share(ShareParams(files: [await _archivo(bytes, nombre, 'image/png')], text: 'Mi año en Caudal ${_r!.anio}'));
      }, 'No se pudo compartir');

  Future<void> _guardar() => _trabajo(() async {
        final bytes = await _png(_capitulos[_i], altoHistoria);
        await Gal.putImageBytes(bytes, name: 'caudal_mi_anio_${DateTime.now().millisecondsSinceEpoch}', album: 'Caudal');
        if (mounted) _aviso('Guardada en tu galería (álbum Caudal)');
      }, 'No se pudo guardar');

  Future<void> _video() async {
    if (_ocupado || _r == null || !_donador || kIsWeb) return;
    final caps = capitulosVideo(_capitulos);
    final guion = GuionVideoAnual.paraCapitulos(caps.length);
    setState(() {
      _ocupado = true;
      _videoProgreso = 0;
      _cancelarVideo = false;
    });
    _pausar();
    try {
      final imagenes = <List<int>>[];
      for (final (i, c) in caps.indexed) {
        if (_cancelarVideo || !mounted) throw VideoCancelado();
        imagenes.add(await _png(c, altoHistoria));
        if (mounted) setState(() => _videoProgreso = 0.3 * (i + 1) / caps.length);
      }
      final ruta = await crearVideoAnual(
        imagenesPng: imagenes,
        guion: guion,
        cancelado: () => _cancelarVideo || !mounted,
        progreso: (v) {
          if (mounted) setState(() => _videoProgreso = 0.3 + 0.7 * v);
        },
      );
      if (!mounted) return;
      setState(() => _videoProgreso = null);
      await _ofrecerVideo(ruta);
    } on VideoCancelado {
      if (mounted) _aviso('Se canceló el video');
    } catch (e) {
      if (mounted) _aviso('No se pudo crear el video. Vuelve a intentarlo.');
    } finally {
      if (mounted) {
        setState(() {
          _ocupado = false;
          _videoProgreso = null;
        });
      }
    }
  }

  Future<void> _ofrecerVideo(String ruta) => showModalBottomSheet<void>(
        context: context,
        builder: (c) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const ListTile(title: Text('Tu video está listo', style: TextStyle(fontWeight: FontWeight.w900))),
            ListTile(
              leading: const Icon(Icons.ios_share_rounded),
              title: const Text('Compartir'),
              onTap: () {
                Navigator.pop(c);
                unawaited(SharePlus.instance
                    .share(ShareParams(files: [XFile(ruta, mimeType: 'video/mp4')], text: 'Mi año en Caudal ${_r?.anio ?? ''}')));
              },
            ),
            ListTile(
              leading: const Icon(Icons.download_rounded),
              title: const Text('Guardar en la galería'),
              onTap: () async {
                Navigator.pop(c);
                try {
                  await Gal.putVideo(ruta, album: 'Caudal');
                  if (mounted) _aviso('Video guardado en tu galería (álbum Caudal)');
                } catch (_) {
                  if (mounted) _aviso('No se pudo guardar el video.');
                }
              },
            ),
          ]),
        ),
      );

  void _mezclar() {
    final r = _r;
    if (r == null) return;
    _pausar();
    Caudal.leer(context).mezclarSeleccion(pistasParaMezcla(r), perfil: PerfilMezcla.suave);
  }

  // ---- la pantalla

  @override
  Widget build(BuildContext context) {
    final r = _r;
    final historia = r != null && r.suficiente;
    // cada capítulo pinta la pantalla entera de su color (también detrás de las barras y los botones)
    final fondo = historia ? fondoCapitulo(_capitulos[_i.clamp(0, _capitulos.length - 1)]) : azulAnual;
    final tinta = tintaSobre(fondo);
    return Scaffold(
      backgroundColor: fondo,
      body: AnimatedContainer(
        duration: _quieto ? Duration.zero : const Duration(milliseconds: 280),
        curve: Curves.easeOut,
        color: fondo,
        child: SafeArea(
          child: r == null
              ? Center(
                  child: _error != null
                      ? Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(_error!,
                              textAlign: TextAlign.center, style: TextStyle(color: tinta, fontSize: 16, fontWeight: FontWeight.w600)))
                      : CircularProgressIndicator.adaptive(valueColor: AlwaysStoppedAnimation(tinta)))
              : !r.suficiente
                  ? Stack(children: [_PocasEscuchas(r: r, tinta: tinta), _cerrar(tinta)])
                  : _historia(r, fondo, tinta),
        ),
      ),
    );
  }

  Widget _cerrar(Color tinta) => Align(
        alignment: Alignment.topRight,
        child: IconButton(
          tooltip: 'Cerrar',
          icon: Icon(Icons.close_rounded, color: tinta),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      );

  Widget _historia(ResumenAnual r, Color fondo, Color tinta) {
    final caps = _capitulos;
    _i = _i.clamp(0, caps.length - 1);
    final cap = caps[_i];
    final extras = capitulosDe(r, donador: true, comunidad: _comunidad != null).length - caps.length;
    // El capítulo pinta la pantalla entera (su color y sus formas llegan a los bordes); las barras y los
    // botones van encima, y el contenido del capítulo se aparta de ellos con [TarjetaAnual.margen].
    const arriba = 56.0;
    final abajo = 66.0 + (_videoProgreso != null ? 52.0 : 0.0);
    return Stack(children: [
      Positioned.fill(
        child: LayoutBuilder(builder: (context, caja) {
          final w = caja.maxWidth, h = caja.maxHeight;
          final medida = lienzoEnPantalla(w, h, arriba, abajo);
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) => d.localPosition.dx < w / 3 ? _ir(_i - 1) : _ir(_i + 1),
            onLongPressStart: (_) => _pausar(),
            onLongPressEnd: (_) => _seguir(),
            onVerticalDragEnd: (d) {
              if ((d.primaryVelocity ?? 0) > 300) Navigator.of(context).maybePop();
            },
            child: FittedBox(
              fit: BoxFit.contain,
              child: Semantics(
                label: '${nombresCapitulo[cap] ?? cap}. Capítulo ${_i + 1} de ${caps.length}',
                child: TarjetaAnual(
                  key: ValueKey(cap),
                  capitulo: cap,
                  r: r,
                  alto: medida.alto,
                  margen: medida.margen,
                  t: _entrada,
                  fase: _quieto ? 1 : _reloj.value,
                  donador: _donador,
                  comunidad: _comunidad,
                  compartir: _compartir,
                  interactivo: true,
                  extrasDonador: extras,
                  acciones: AccionesAnual(
                    alMezclar: _mezclar,
                    alSumar: () => _sumar(true),
                    alNoSumar: () => _sumar(false),
                    alDonar: () {
                      _pausar();
                      mostrarDonar(context);
                    },
                  ),
                ),
              ),
            ),
          );
        }),
      ),
      Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
          child: Row(children: [
            Expanded(child: _Barras(total: caps.length, actual: _i, avance: _quieto ? 1 : _reloj.value, tinta: tinta)),
            _cerrar(tinta),
          ]),
        ),
        const Spacer(),
        if (_videoProgreso != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 8, 4),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Preparando tu video…', style: TextStyle(color: tinta, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  LinearProgressIndicator(value: _videoProgreso, color: tinta, backgroundColor: tinta.withValues(alpha: 0.2)),
                ]),
              ),
              TextButton(
                  onPressed: () => setState(() => _cancelarVideo = true),
                  style: TextButton.styleFrom(foregroundColor: tinta),
                  child: const Text('Cancelar')),
            ]),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
          child: Row(children: [
            _Accion(Icons.ios_share_rounded, 'Compartir', _ocupado ? null : () => _compartirImagen(cuadrada: false),
                fondo: fondo, tinta: tinta, principal: true),
            _Accion(Icons.crop_square_rounded, 'Cuadrada', _ocupado ? null : () => _compartirImagen(cuadrada: true), fondo: fondo, tinta: tinta),
            if (!kIsWeb) _Accion(Icons.download_rounded, 'Guardar', _ocupado ? null : _guardar, fondo: fondo, tinta: tinta),
            if (_donador && !kIsWeb)
              _Accion(Icons.movie_creation_outlined, 'Video', _ocupado ? null : _video, fondo: fondo, tinta: tinta),
          ]),
        ),
      ]),
    ]);
  }
}

/// Cómo se pinta el lienzo (360 de ancho) en una pantalla de [ancho] x [alto] con [arriba] y [abajo]
/// tapados por las barras y los botones: su alto y su margen, en medidas del lienzo. Llena la pantalla
/// entera; solo si lo útil quedara por debajo de [altoMinimoPantalla] se encoge (con bandas del mismo
/// color a los lados).
({double alto, EdgeInsets margen}) lienzoEnPantalla(double ancho, double alto, double arriba, double abajo) {
  if (ancho <= 0 || alto <= 0) return (alto: altoHistoria, margen: EdgeInsets.zero);
  var escala = ancho / anchoLienzo;
  var a = alto / escala;
  if (a - (arriba + abajo) / escala < altoMinimoPantalla) {
    // no cabe a lo ancho: manda el alto
    final tapado = (arriba + abajo) / alto;
    a = altoMinimoPantalla / (1 - tapado.clamp(0.0, 0.6));
    escala = alto / a;
  }
  return (alto: a, margen: EdgeInsets.only(top: arriba / escala, bottom: abajo / escala));
}

/// El PNG de una tarjeta ya pintada (x3: 360 → 1080 de ancho).
Future<Uint8List> pngDeTarjeta(RenderRepaintBoundary ro) async {
  final imagen = await ro.toImage(pixelRatio: 1080 / anchoLienzo);
  try {
    final datos = await imagen.toByteData(format: ui.ImageByteFormat.png);
    if (datos == null) throw StateError('no se pudo dibujar la imagen');
    return datos.buffer.asUint8List();
  } finally {
    imagen.dispose();
  }
}

/// Los botones de abajo, en los colores del capítulo: el principal en negativo, los demás con borde.
/// Los cuatro miden lo mismo y llevan el icono sobre el texto, así el texto cabe igual en cualquier teléfono.
class _Accion extends StatelessWidget {
  const _Accion(this.icono, this.texto, this.alTocar, {required this.fondo, required this.tinta, this.principal = false});
  final IconData icono;
  final String texto;
  final VoidCallback? alTocar;
  final Color fondo;
  final Color tinta;
  final bool principal;

  @override
  Widget build(BuildContext context) {
    final activo = alTocar != null;
    final frente = principal ? fondo : tinta;
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Material(
          color: principal ? tinta.withValues(alpha: activo ? 1 : 0.4) : Colors.transparent,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16), side: principal ? BorderSide.none : BorderSide(color: tinta, width: 1.5)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: alTocar,
            child: SizedBox(
              height: 52,
              child: Opacity(
                opacity: activo || principal ? 1 : 0.5,
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Icon(icono, size: 19, color: frente),
                  const SizedBox(height: 2),
                  Text(texto,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: frente)),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Las barras de arriba, una por capítulo: las vistas llenas, la actual llenándose.
class _Barras extends StatelessWidget {
  const _Barras({required this.total, required this.actual, required this.avance, required this.tinta});
  final int total;
  final int actual;
  final double avance;
  final Color tinta;

  @override
  Widget build(BuildContext context) => Row(children: [
        for (var i = 0; i < total; i++)
          Expanded(
            child: Container(
              height: 3,
              margin: const EdgeInsets.symmetric(horizontal: 1.5),
              decoration: BoxDecoration(color: tinta.withValues(alpha: 0.25), borderRadius: BorderRadius.circular(2)),
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: i < actual ? 1 : i == actual ? avance.clamp(0.0, 1.0) : 0,
                child: Container(decoration: BoxDecoration(color: tinta, borderRadius: BorderRadius.circular(2))),
              ),
            ),
          ),
      ]);
}

/// Con muy pocas escuchas el resumen no cuenta nada: se explica con cariño.
class _PocasEscuchas extends StatelessWidget {
  const _PocasEscuchas({required this.r, required this.tinta});
  final ResumenAnual r;
  final Color tinta;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.hourglass_empty_rounded, size: 52, color: tinta),
            const SizedBox(height: 14),
            Text('Todavía es pronto para tu resumen',
                textAlign: TextAlign.center, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, letterSpacing: -0.6, color: tinta)),
            const SizedBox(height: 8),
            Text(
              r.vacio
                  ? 'Aún no hay escuchas de ${r.anio}. Pon música y cuando junte un poco volvemos a mirar.'
                  : 'Llevas ${r.escuchas} ${r.escuchas == 1 ? 'escucha' : 'escuchas'} en ${r.diasConMusica} '
                      '${r.diasConMusica == 1 ? 'día' : 'días'}. Con unas ${ResumenAnual.escuchasMinimas} escuchas en '
                      '${ResumenAnual.diasMinimos} días distintos ya podemos contarte tu año.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, height: 1.35, color: tinta),
            ),
          ]),
        ),
      );
}
