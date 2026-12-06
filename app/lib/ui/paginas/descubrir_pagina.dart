// El modo «Descubrir»: a pantalla completa, fragmentos de 15 s de canciones nuevas para ti, una tarjeta tras
// otra. Deslizar a la derecha la lleva a Tus me gusta, a la izquierda la salta y hacia arriba la guarda (en la
// cola o en una lista). Con teclado: ← → ↑, espacio para pausar y Esc para salir.
//
// Suena con el mismo sistema que las historias (SonidoHistorias): al entrar se guarda lo que sonaba y al salir
// vuelve tal cual; lo que se mandó a la cola se añade entonces. El mazo está en nucleo/descubrir.dart.

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../nucleo/coleccion.dart' show Json;
import '../../nucleo/descubrir.dart';
import '../../nucleo/historias.dart' show SonidoHistorias;
import '../../reproduccion/reproductor.dart';
import '../comunes.dart';
import '../plataforma.dart' show Haptico;
import '../servicios.dart';
import '../tema.dart';
import 'historias_ui.dart' show controlDeHistorias;

class DescubrirPagina extends StatefulWidget {
  const DescubrirPagina({super.key, this.fuentes, this.sonido});

  /// Para pruebas: de dónde salen las canciones y cómo suenan.
  final FuentesDescubrir? fuentes;
  final SonidoHistorias? sonido;

  static Future<void> abrir(BuildContext context) => Navigator.of(context, rootNavigator: true).push(
        PageRouteBuilder<void>(
          transitionDuration: const Duration(milliseconds: 380),
          reverseTransitionDuration: const Duration(milliseconds: 260),
          pageBuilder: (_, _, _) => const DescubrirPagina(),
          transitionsBuilder: (_, a, _, hijo) {
            final c = CurvedAnimation(parent: a, curve: Curves.easeOutCubic);
            return FadeTransition(
              opacity: c,
              child: SlideTransition(
                  position: Tween(begin: const Offset(0, 0.06), end: Offset.zero).animate(c), child: hijo),
            );
          },
        ),
      );

  @override
  State<DescubrirPagina> createState() => _DescubrirPaginaState();
}

class _DescubrirPaginaState extends State<DescubrirPagina> with SingleTickerProviderStateMixin {
  MazoDescubrir? _mazo;
  SonidoHistorias? _sonido;
  Reproductor? _r;
  Servicios? _s;

  /// Cuánto se movió la tarjeta de arriba (con el dedo o al salir volando).
  Offset _arrastre = Offset.zero;
  late final AnimationController _vuelo = AnimationController(vsync: this);
  final _foco = FocusNode(debugLabel: 'descubrir');
  Animation<Offset>? _animVuelo;
  bool _ocupada = false;

  final ValueNotifier<double> _progreso = ValueNotifier(0);
  Timer? _reloj;
  DateTime? _desde;
  bool _pausado = false;
  bool _sinSonido = false;
  int _gen = 0;
  int _corazones = 0;

  /// cargando | listo | vacio
  String _estado = 'cargando';
  final List<Json> _paraLaCola = [];

  @override
  void initState() {
    super.initState();
    _vuelo.addListener(() {
      final a = _animVuelo;
      if (a != null) setState(() => _arrastre = a.value);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _arrancar());
  }

  Future<void> _arrancar() async {
    if (!mounted) return;
    final s = _s = Caudal.leer(context);
    _r = s.reproductor;
    final sonido = _sonido = widget.sonido ?? SonidoHistorias(controlDeHistorias(s.reproductor));
    await sonido.abrir();
    final mazo = _mazo = MazoDescubrir(widget.fuentes ?? FuentesDescubrir.de(s.coleccion));
    final hay = await mazo.preparar();
    if (!mounted) return;
    setState(() => _estado = hay ? 'listo' : 'vacio');
    _reloj = Timer.periodic(const Duration(milliseconds: 100), (_) => _tic());
    if (hay) _sonarActual();
  }

  Future<void> _reintentar() async {
    final mazo = _mazo;
    if (mazo == null) return;
    setState(() => _estado = 'cargando');
    bool hay;
    if (mazo.preparado) {
      await mazo.rellenar();
      hay = !mazo.vacio;
    } else {
      hay = await mazo.preparar();
    }
    if (!mounted) return;
    setState(() => _estado = hay ? 'listo' : 'vacio');
    if (hay) _sonarActual();
  }

  /// Suena la de arriba desde el inicio de su fragmento.
  Future<void> _sonarActual() async {
    final p = _mazo?.actual;
    final sonido = _sonido;
    if (p == null || sonido == null) return;
    final gen = ++_gen;
    _desde = null;
    _pausado = false;
    _progreso.value = 0;
    final ok = await sonido.sonarPista(p, Descubrir.inicio(p));
    if (!mounted || gen != _gen) return;
    setState(() => _sinSonido = !ok);
    if (ok) {
      _desde = DateTime.now();
      if (_pausado) {
        _pausadoEn = _desde; // se pausó mientras cargaba
        sonido.pausar();
      }
    }
  }

  /// El reloj del fragmento: al llegar a 15 s vuelve a empezar.
  void _tic() {
    final d = _desde;
    if (d == null || _pausado) return;
    final t = DateTime.now().difference(d).inMilliseconds / (Descubrir.segundos * 1000);
    if (t >= 1) {
      _progreso.value = 1;
      _sonarActual();
    } else {
      _progreso.value = t;
    }
  }

  void _pausar(bool si) {
    final sonido = _sonido;
    if (sonido == null || _mazo?.actual == null) return;
    if (si && !_pausado) {
      _pausado = true;
      _pausadoEn = DateTime.now();
      sonido.pausar();
    } else if (!si && _pausado) {
      final antes = _pausadoEn;
      final d = _desde;
      if (antes != null && d != null) _desde = d.add(DateTime.now().difference(antes));
      _pausado = false;
      sonido.reanudar();
    }
    setState(() {});
  }

  DateTime? _pausadoEn;

  @override
  void dispose() {
    _reloj?.cancel();
    _vuelo.dispose();
    _foco.dispose();
    _progreso.dispose();
    final r = _r;
    final pendientes = List<Json>.of(_paraLaCola);
    final sonido = _sonido;
    // vuelve lo que sonaba y, detrás, lo que se mandó a la cola
    (sonido?.cerrar() ?? Future<void>.value()).then((_) {
      if (pendientes.isNotEmpty) r?.agregarACola(pendientes);
    });
    super.dispose();
  }

  // ------------------------------------------------------------ decidir

  Future<void> _animarA(Offset destino, {int ms = 260, Curve curva = Curves.easeInCubic}) async {
    _animVuelo = Tween(begin: _arrastre, end: destino).animate(CurvedAnimation(parent: _vuelo, curve: curva));
    _vuelo.duration = Duration(milliseconds: ms);
    await _vuelo.forward(from: 0);
    _animVuelo = null;
  }

  Future<void> _volver() => _animarA(Offset.zero, ms: 320, curva: Curves.elasticOut);

  /// La de arriba se va: «me_gusta», «saltar» o «guardar».
  Future<void> _decidir(String como, Size zona) async {
    final mazo = _mazo;
    final p = mazo?.actual;
    if (mazo == null || p == null || _ocupada) return;
    _ocupada = true;
    try {
      if (como == 'guardar') {
        final donde = await _elegirDondeGuardar(p);
        if (!mounted) return;
        _foco.requestFocus(); // las flechas siguen funcionando al cerrar la hoja
        if (donde == null) {
          await _volver();
          return;
        }
        if (donde == 'cola') {
          _paraLaCola.add(p);
          _aviso('Se añadirá a tu cola al salir de Descubrir');
        } else {
          final ok = await _s!.anadirALista(context, [p]);
          if (!mounted) return;
          if (!ok) {
            await _volver();
            return;
          }
        }
      }
      Haptico.seleccion();
      if (como == 'me_gusta') {
        final col = _s?.coleccion;
        if (col != null && !col.meGusta('${p['clave'] ?? ''}')) await col.alternarMeGusta(p);
        setState(() => _corazones++);
      }
      final destino = switch (como) {
        'me_gusta' => Offset(zona.width * 1.4, _arrastre.dy + 40),
        'saltar' => Offset(-zona.width * 1.4, _arrastre.dy + 40),
        _ => Offset(_arrastre.dx, -zona.height * 1.1),
      };
      await _animarA(destino);
      if (!mounted) return;
      final antes = mazo.actual;
      final pasando = mazo.pasar(como); // quita la de arriba al momento; si quedan pocas, busca más
      setState(() => _arrastre = Offset.zero);
      if (!identical(antes, mazo.actual) && mazo.actual != null) _sonarActual();
      final habia = mazo.actual != null;
      await pasando;
      if (!mounted) return;
      setState(() => _estado = mazo.vacio ? 'vacio' : 'listo');
      if (!habia && mazo.actual != null) _sonarActual();
    } finally {
      _ocupada = false;
    }
  }

  Future<String?> _elegirDondeGuardar(Json p) => showModalBottomSheet<String>(
        context: context,
        useRootNavigator: true,
        showDragHandle: true,
        constraints: const BoxConstraints(maxWidth: 520),
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Portada(url: '${p['miniatura'] ?? ''}', lado: 52, radio: 10),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${p['titulo'] ?? ''}',
                        maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                    Text('${p['artista'] ?? ''}',
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: C.texto2)),
                  ]),
                ),
              ]),
              const SizedBox(height: 10),
              ListTile(
                leading: const Icon(Icons.queue_music_rounded),
                title: const Text('Añadir a la cola', style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: const Text('Sonará cuando salgas de Descubrir', style: TextStyle(color: C.texto2)),
                onTap: () => Navigator.of(ctx).pop('cola'),
              ),
              ListTile(
                leading: const Icon(Icons.playlist_add_rounded),
                title: const Text('Añadir a una lista', style: TextStyle(fontWeight: FontWeight.w700)),
                onTap: () => Navigator.of(ctx).pop('lista'),
              ),
            ]),
          ),
        ),
      );

  void _aviso(String t) {
    final m = ScaffoldMessenger.maybeOf(context);
    m?.hideCurrentSnackBar();
    m?.showSnackBar(SnackBar(content: Text(t), duration: const Duration(seconds: 2)));
  }

  // ------------------------------------------------------------ gestos y teclado

  void _soltar(DragEndDetails d, Size zona) {
    final v = d.velocity.pixelsPerSecond;
    final x = _arrastre.dx, y = _arrastre.dy;
    if (-y > zona.height * 0.18 && -y > x.abs() || v.dy < -1400 && v.dy.abs() > v.dx.abs()) {
      _decidir('guardar', zona);
    } else if (x > zona.width * 0.26 || v.dx > 1100) {
      _decidir('me_gusta', zona);
    } else if (x < -zona.width * 0.26 || v.dx < -1100) {
      _decidir('saltar', zona);
    } else {
      _volver();
    }
  }

  KeyEventResult _tecla(KeyEvent e, Size zona) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.arrowRight) {
      _decidir('me_gusta', zona);
    } else if (k == LogicalKeyboardKey.arrowLeft) {
      _decidir('saltar', zona);
    } else if (k == LogicalKeyboardKey.arrowUp) {
      _decidir('guardar', zona);
    } else if (k == LogicalKeyboardKey.space) {
      _pausar(!_pausado);
    } else if (k == LogicalKeyboardKey.escape) {
      Navigator.of(context).maybePop();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  // ------------------------------------------------------------ pantalla

  @override
  Widget build(BuildContext context) {
    final p = _mazo?.actual;
    return Scaffold(
      backgroundColor: const Color(0xFF07060D),
      body: LayoutBuilder(builder: (context, caja) {
        final zona = Size(caja.maxWidth, caja.maxHeight);
        return Focus(
          focusNode: _foco,
          autofocus: true,
          onKeyEvent: (_, e) => _tecla(e, zona),
          child: Stack(fit: StackFit.expand, children: [
            _Fondo(pista: p),
            SafeArea(
              child: Column(children: [
                _barra(context),
                Expanded(child: _centro(zona)),
                _botones(zona),
                const SizedBox(height: 6),
                const Text('Desliza: → me gusta · ← saltar · ↑ guardar',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0x99FFFFFF))),
                const SizedBox(height: 12),
              ]),
            ),
            // el corazón que late al dar me gusta
            if (_corazones > 0)
              IgnorePointer(
                child: Center(
                  child: TweenAnimationBuilder<double>(
                    key: ValueKey(_corazones),
                    tween: Tween(begin: 0, end: 1),
                    duration: const Duration(milliseconds: 700),
                    builder: (_, t, _) => Opacity(
                      opacity: t < 0.6 ? 1 : (1 - (t - 0.6) / 0.4),
                      child: Transform.scale(
                        scale: 0.4 + 1.1 * Curves.elasticOut.transform(math.min(1, t * 1.6)),
                        child: const Icon(Icons.favorite_rounded, size: 120, color: Color(0xFFFF4D8D),
                            shadows: [Shadow(color: Color(0x88FF4D8D), blurRadius: 40)]),
                      ),
                    ),
                  ),
                ),
              ),
          ]),
        );
      }),
    );
  }

  Widget _barra(BuildContext context) {
    final mazo = _mazo;
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 4, 14, 0),
      child: Row(children: [
        IconButton(
          tooltip: 'Salir de Descubrir',
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32, color: Colors.white),
        ),
        const SizedBox(width: 2),
        const Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Descubrir', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: Colors.white)),
            Text('Canciones nuevas para ti, 15 segundos cada una',
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xB3FFFFFF))),
          ]),
        ),
        if (mazo != null && mazo.gustadas > 0)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(color: const Color(0x33FF4D8D), borderRadius: BorderRadius.circular(20)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.favorite_rounded, size: 15, color: Color(0xFFFF4D8D)),
              const SizedBox(width: 4),
              Text('${mazo.gustadas}', style: const TextStyle(fontWeight: FontWeight.w900, color: Colors.white)),
            ]),
          ),
      ]),
    );
  }

  Widget _centro(Size zona) {
    final mazo = _mazo;
    if (_estado == 'cargando' || (mazo != null && mazo.vacio && mazo.buscando)) {
      return const _Mensaje(
          icono: Icons.travel_explore_rounded, titulo: 'Buscando canciones nuevas para ti…', cargando: true);
    }
    if (mazo == null || mazo.vacio) {
      return _Mensaje(
        icono: Icons.wifi_off_rounded,
        titulo: 'No hay canciones nuevas ahora',
        texto: 'Descubrir necesita internet y algo de lo que escuchas para saber qué te puede gustar. '
            'Escucha un poco más o revisa tu conexión.',
        accion: ('Intentar otra vez', _reintentar),
      );
    }
    return LayoutBuilder(builder: (context, c) {
      final ancho = math.min(c.maxWidth - 44, 420.0);
      final alto = math.min(c.maxHeight - 16, ancho * 1.38);
      final tamTarjeta = Size(ancho, alto);
      final siguiente = mazo.siguiente;
      final x = _arrastre.dx;
      // la de atrás se acerca a medida que la de arriba se va
      final ida = (_arrastre.distance / (zona.width * 0.5)).clamp(0.0, 1.0);
      return Center(
        child: SizedBox(
          width: ancho,
          height: alto,
          child: Stack(clipBehavior: Clip.none, children: [
            if (siguiente != null)
              Transform.translate(
                offset: Offset(0, 14 * (1 - ida)),
                child: Transform.scale(
                  scale: 0.93 + 0.07 * ida,
                  child: Opacity(
                    opacity: 0.55 + 0.45 * ida,
                    child: _Tarjeta(key: ValueKey('t_${Descubrir.id(siguiente)}'), pista: siguiente, tam: tamTarjeta),
                  ),
                ),
              ),
            GestureDetector(
              onPanUpdate: _ocupada ? null : (d) => setState(() => _arrastre += d.delta),
              onPanEnd: _ocupada ? null : (d) => _soltar(d, zona),
              onLongPressStart: (_) => _pausar(true),
              onLongPressEnd: (_) => _pausar(false),
              onTap: () => _pausar(!_pausado),
              child: Transform.translate(
                offset: _arrastre,
                child: Transform.rotate(
                  angle: (x / zona.width) * 0.32,
                  child: _Tarjeta(
                    key: ValueKey('t_${Descubrir.id(mazo.actual!)}'),
                    pista: mazo.actual!,
                    tam: tamTarjeta,
                    progreso: _progreso,
                    pausado: _pausado,
                    sinSonido: _sinSonido,
                    arrastre: _arrastre,
                    zona: zona,
                  ),
                ),
              ),
            ),
          ]),
        ),
      );
    });
  }

  Widget _botones(Size zona) {
    final activo = _mazo?.actual != null && !_ocupada;
    Widget boton(IconData i, Color c, double lado, String ayuda, String como) => Tooltip(
          message: ayuda,
          child: Material(
            color: Colors.white.withValues(alpha: 0.08),
            shape: CircleBorder(side: BorderSide(color: c.withValues(alpha: 0.55), width: 1.6)),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: activo ? () => _decidir(como, zona) : null,
              child: SizedBox(width: lado, height: lado, child: Icon(i, color: c, size: lado * 0.46)),
            ),
          ),
        );
    return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      boton(Icons.close_rounded, const Color(0xFFFF6B6B), 64, 'Saltar (←)', 'saltar'),
      const SizedBox(width: 22),
      boton(Icons.playlist_add_rounded, const Color(0xFF7DD3FC), 52, 'Guardar en la cola o en una lista (↑)', 'guardar'),
      const SizedBox(width: 22),
      boton(Icons.favorite_rounded, const Color(0xFFFF4D8D), 64, 'Me gusta (→)', 'me_gusta'),
    ]);
  }
}

/// El fondo: la carátula de la que suena, muy desenfocada, que cambia con un fundido.
class _Fondo extends StatelessWidget {
  const _Fondo({required this.pista});
  final Json? pista;

  @override
  Widget build(BuildContext context) {
    final url = '${pista?['miniatura'] ?? ''}';
    return Stack(fit: StackFit.expand, children: [
      AnimatedSwitcher(
        duration: const Duration(milliseconds: 600),
        child: url.isEmpty
            ? const SizedBox.expand(key: ValueKey('sin'))
            : LayoutBuilder(
                key: ValueKey(url),
                builder: (_, c) => Opacity(
                  opacity: 0.55,
                  child: ImageFiltered(
                    imageFilter: ImageFilter.blur(sigmaX: 46, sigmaY: 46),
                    child: Transform.scale(
                        scale: 1.5, child: Portada(url: url, lado: c.maxWidth, alto: c.maxHeight, radio: 0)),
                  ),
                ),
              ),
      ),
      const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x66000000), Color(0x22000000), Color(0xCC000000)],
          ),
        ),
      ),
    ]);
  }
}

/// Una tarjeta: la carátula grande, la canción, el avance del fragmento y los sellos al arrastrar.
class _Tarjeta extends StatelessWidget {
  const _Tarjeta({
    super.key,
    required this.pista,
    required this.tam,
    this.progreso,
    this.pausado = false,
    this.sinSonido = false,
    this.arrastre = Offset.zero,
    this.zona = Size.zero,
  });

  final Json pista;
  final Size tam;
  final ValueNotifier<double>? progreso;
  final bool pausado;
  final bool sinSonido;
  final Offset arrastre;
  final Size zona;

  Widget _sello(String texto, Color color, double opacidad, double angulo) => Opacity(
        opacity: opacidad.clamp(0.0, 1.0),
        child: Transform.rotate(
          angle: angulo,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              border: Border.all(color: color, width: 3.5),
              borderRadius: BorderRadius.circular(12),
              color: Colors.black.withValues(alpha: 0.25),
            ),
            child: Text(texto,
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, letterSpacing: 2, color: color)),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final url = '${pista['miniatura'] ?? ''}';
    final w = zona.width <= 0 ? 1.0 : zona.width;
    final h = zona.height <= 0 ? 1.0 : zona.height;
    final gusta = arrastre.dx / (w * 0.26);
    final salta = -arrastre.dx / (w * 0.26);
    final guarda = -arrastre.dy / (h * 0.18) - arrastre.dx.abs() / (w * 0.3);
    return Container(
      width: tam.width,
      height: tam.height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(30),
        color: const Color(0xFF15131F),
        boxShadow: const [BoxShadow(color: Color(0x99000000), blurRadius: 30, offset: Offset(0, 14))],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(fit: StackFit.expand, children: [
        Portada(url: url, lado: tam.width, alto: tam.height, radio: 0, icono: Icons.music_note_rounded),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x33000000), Colors.transparent, Color(0xE6000000)],
              stops: [0, 0.42, 1],
            ),
          ),
        ),
        Positioned(
          left: 16,
          top: 16,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.45), borderRadius: BorderRadius.circular(20)),
            child: const Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.auto_awesome_rounded, size: 14, color: Color(0xFFFDE68A)),
              SizedBox(width: 5),
              Text('Nueva para ti', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Colors.white)),
            ]),
          ),
        ),
        if (pausado)
          const Center(
            child: CircleAvatar(
              radius: 34,
              backgroundColor: Color(0x99000000),
              child: Icon(Icons.pause_rounded, size: 40, color: Colors.white),
            ),
          ),
        Positioned(
          left: 20,
          right: 20,
          bottom: 20,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${pista['titulo'] ?? ''}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w900, color: Colors.white, height: 1.1)),
            const SizedBox(height: 4),
            Text('${pista['artista'] ?? ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: Color(0xD9FFFFFF))),
            const SizedBox(height: 14),
            if (sinSonido)
              const Text('No se pudo sonar este fragmento. Puedes decidir igual.',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFFFCA5A5)))
            else if (progreso != null)
              ValueListenableBuilder<double>(
                valueListenable: progreso!,
                builder: (_, t, _) => Row(children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: t.clamp(0.0, 1.0),
                        minHeight: 5,
                        backgroundColor: Colors.white.withValues(alpha: 0.18),
                        valueColor: const AlwaysStoppedAnimation(Colors.white),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text('${(Descubrir.segundos * (1 - t.clamp(0.0, 1.0))).ceil()} s',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Colors.white)),
                ]),
              ),
          ]),
        ),
        if (progreso != null) ...[
          Positioned(left: 22, top: 58, child: _sello('ME GUSTA', const Color(0xFF4ADE80), gusta, -0.22)),
          Positioned(right: 22, top: 58, child: _sello('SALTAR', const Color(0xFFFF6B6B), salta, 0.22)),
          Positioned(
              left: 0, right: 0, top: tam.height * 0.36,
              child: Center(child: _sello('GUARDAR', const Color(0xFF7DD3FC), guarda, 0))),
        ],
      ]),
    );
  }
}

class _Mensaje extends StatelessWidget {
  const _Mensaje({required this.icono, required this.titulo, this.texto = '', this.cargando = false, this.accion});
  final IconData icono;
  final String titulo;
  final String texto;
  final bool cargando;
  final (String, VoidCallback)? accion;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icono, size: 56, color: Colors.white70),
            const SizedBox(height: 14),
            Text(titulo,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: Colors.white)),
            if (texto.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(texto, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, height: 1.35)),
            ],
            if (cargando) ...[
              const SizedBox(height: 18),
              const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3, color: Colors.white)),
            ],
            if (accion != null) ...[
              const SizedBox(height: 18),
              FilledButton(onPressed: accion!.$2, child: Text(accion!.$1)),
            ],
          ]),
        ),
      );
}
