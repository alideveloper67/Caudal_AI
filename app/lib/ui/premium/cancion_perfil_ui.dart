import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable, kIsWeb;
import 'package:flutter/material.dart';

import '../../nucleo/ahorro.dart';
import '../../nucleo/cancion_perfil.dart';
import '../../nucleo/coleccion.dart' show Json;
import '../../nucleo/nube.dart';
import '../../nucleo/premium.dart';
import '../../nucleo/social.dart' show Social, Subida;
import '../../nucleo/vida_app.dart';
import '../../reproduccion/jugador.dart';
import '../../reproduccion/reproductor.dart';
import '../comunes.dart' show Portada;
import '../paginas/perfil_comun.dart' show socialDe, textoSinConexion;
import '../servicios.dart';
import '../tema.dart';
import 'beneficios_donador_pagina.dart';
import 'elegir_cancion.dart';
import 'estilo_premium.dart';

// La canción de fondo del perfil (beneficio de donador): la sección para elegirla en «Beneficios de donador»,
// la franja que suena en el perfil y el ajuste del visitante «Reproducir canciones de perfiles».

/// El motor aparte de la app para los fragmentos (null en la web: allí solo suena el reproductor principal).
FragmentoPerfil? fragmentoPerfilDe(BuildContext context) {
  if (kIsWeb) return null;
  try {
    final s = Caudal.leer(context);
    final r = s.reproductor;
    return FragmentoPerfil(
      resolver: (vid) => s.streams.resolver(vid, video: false),
      crearMotor: Jugador.crearAparte,
      musicaSonando: () => r.estado == EstadoRepro.sonando || r.estado == EstadoRepro.cargando,
      pausarMusica: r.pausar,
      reanudarMusica: r.reanudar,
    );
  } catch (_) {
    return null;
  }
}

String _mmss(int s) => '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';

// =============================================================== en el perfil

/// La franja de la canción de fondo en el perfil. Si la persona no tiene (o no se puede oír), no ocupa nada.
///
/// En el perfil de otra persona suena sola, suave, si el visitante no está escuchando nada, tiene encendido
/// «Reproducir canciones de perfiles» y no está con el ahorro de datos. Si ya hay música, no la interrumpe:
/// solo ofrece «Escuchar su canción» (que pausa lo suyo y lo devuelve al terminar). Al salir del perfil, calla.
class CancionDePerfil extends StatefulWidget {
  const CancionDePerfil({
    super.key,
    required this.usuario,
    required this.color,
    this.propio = false,
    this.nombre = '',
    this.fragmento,
    this.cargar,
  });

  final String usuario;
  final Color color;
  final bool propio;

  /// Cómo se llama la persona (para «Sonando la canción de Ana»).
  final String nombre;

  /// Para las pruebas: el motor de los fragmentos y de dónde sale la canción.
  final FragmentoPerfil? fragmento;
  final Future<CancionPerfil?> Function()? cargar;

  @override
  State<CancionDePerfil> createState() => _CancionDePerfilState();
}

class _CancionDePerfilState extends State<CancionDePerfil> with SingleTickerProviderStateMixin {
  CancionPerfil? _c;
  FragmentoPerfil? _frag;
  Completer<bool>? _anuncio;
  bool _ofrecerApagar = false;
  late final AnimationController _ondas = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void initState() {
    super.initState();
    _c = widget.propio ? null : CancionPerfil.sabida(widget.usuario);
    // la canción de presentación espera a saber si hay canción de donador (si la hay, manda esta)
    if (!widget.propio) _anuncio = CancionPerfil.anunciar(widget.usuario);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      try {
        _repro = Caudal.leer(context).reproductor..addListener(_alCambiarRepro);
      } catch (_) {}
      _cargar();
    });
    VidaApp.primerPlano.addListener(_alCambiarVida);
  }

  Reproductor? _repro;

  /// Si el visitante pone su música mientras suena el fragmento, el fragmento se calla.
  void _alCambiarRepro() {
    final r = _repro;
    if (r != null && r.estado == EstadoRepro.sonando && _frag?.estado.value == EstadoFragmento.sonando) {
      unawaited(_frag!.callar());
    }
  }

  @override
  void dispose() {
    _repro?.removeListener(_alCambiarRepro);
    VidaApp.primerPlano.removeListener(_alCambiarVida);
    _frag?.estado.removeListener(_alCambiarEstado);
    _frag?.soltar();
    if (_anuncio != null && !_anuncio!.isCompleted) _anuncio!.complete(false);
    _ondas.dispose();
    super.dispose();
  }

  void _alCambiarVida() {
    // al salir de la app, el fragmento no se queda sonando
    if (!VidaApp.primerPlano.value) unawaited(_frag?.callar(suave: false));
  }

  void _alCambiarEstado() {
    final sonando = _frag?.estado.value == EstadoFragmento.sonando;
    if (sonando && !_ondas.isAnimating) {
      unawaited(_ondas.repeat());
    } else if (!sonando && _ondas.isAnimating) {
      _ondas.stop();
    }
    if (mounted) setState(() {});
  }

  Future<void> _cargar() async {
    if (!mounted) return;
    CancionPerfil? c;
    if (widget.cargar != null) {
      c = await widget.cargar!();
    } else if (widget.propio) {
      try {
        await MiCancionPerfil.i.cargar(Caudal.leer(context).cuenta.id, socialDe(context));
      } catch (_) {}
      c = Premium.i.activo ? MiCancionPerfil.i.cancion : null;
    } else {
      Social? s;
      try {
        s = socialDe(context);
      } catch (_) {}
      c = s == null ? null : await CancionPerfil.cargar(s, widget.usuario);
    }
    if (_anuncio != null && !_anuncio!.isCompleted) _anuncio!.complete(c != null && c.sonable);
    if (!mounted) return;
    setState(() => _c = c);
    if (c != null && !widget.propio) await _quizasSonar(c);
  }

  FragmentoPerfil? _motor() {
    if (_frag != null) return _frag;
    final f = widget.fragmento ?? fragmentoPerfilDe(context);
    f?.estado.addListener(_alCambiarEstado);
    return _frag = f;
  }

  Future<void> _quizasSonar(CancionPerfil c) async {
    if (!c.sonable || !await CancionesDePerfiles.suenanSolas() || !mounted) return;
    if (!VidaApp.primerPlano.value) return;
    final f = _motor();
    if (f == null) return;
    // si el visitante ya escucha algo, no se toca: queda el botón
    await f.sonar(c);
  }

  Future<void> _escuchar() async {
    final c = _c;
    if (c == null) return;
    final f = _motor();
    if (f == null) {
      // en la web no hay motor aparte: suena completa en el reproductor
      await Caudal.leer(context).reproducirPista(context, c.comoPista());
      return;
    }
    await f.sonar(c, aunqueSuene: true);
  }

  Future<void> _silenciar() async {
    await _frag?.callar();
    if (mounted && !widget.propio && CancionesDePerfiles.encendido.value) setState(() => _ofrecerApagar = true);
  }

  Future<void> _noVolverASonar() async {
    await CancionesDePerfiles.poner(false);
    if (!mounted) return;
    setState(() => _ofrecerApagar = false);
    try {
      Caudal.leer(context).avisar('Listo: las canciones de los perfiles ya no sonarán solas.');
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (widget.propio) {
      return ListenableBuilder(
        listenable: Listenable.merge([MiCancionPerfil.i, Premium.i]),
        builder: (context, _) => _dibujar(Premium.i.activo ? MiCancionPerfil.i.cancion : null),
      );
    }
    return _dibujar(_c);
  }

  Widget _dibujar(CancionPerfil? c) {
    if (c == null || !c.sonable) return const SizedBox.shrink();
    final tono = widget.color;
    final estado = _frag?.estado.value ?? EstadoFragmento.parado;
    final sonando = estado == EstadoFragmento.sonando;
    final cargando = estado == EstadoFragmento.cargando;
    final claro = Color.lerp(tono, Colors.white, 0.5)!;
    final rotulo = sonando
        ? (widget.propio ? 'SONANDO TU CANCIÓN' : 'SONANDO SU CANCIÓN')
        : (widget.propio ? 'TU CANCIÓN DE PERFIL' : 'SU CANCIÓN DE PERFIL');
    return Padding(
      padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.m, Esp.lado, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(
          container: true,
          label: '${widget.propio ? 'Tu canción de perfil' : 'Canción de su perfil'}: ${c.linea}',
          child: AnimatedContainer(
            duration: Mov.normal,
            curve: Mov.curva,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              gradient: LinearGradient(colors: [
                tono.withValues(alpha: sonando ? 0.30 : 0.16),
                C.superficie.withValues(alpha: 0.92),
              ]),
              border: Border.all(color: tono.withValues(alpha: sonando ? 0.6 : 0.28)),
            ),
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
                child: Row(children: [
                  _Disco(url: c.miniatura, girar: sonando ? _ondas : null),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        if (sonando) ...[
                          _Barras(animacion: _ondas, color: claro),
                          const SizedBox(width: 6),
                        ],
                        Flexible(
                          child: Text(rotulo,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 0.7, color: claro)),
                        ),
                      ]),
                      const SizedBox(height: 3),
                      Text(c.titulo.isEmpty ? 'Una canción' : c.titulo,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, height: 1.2)),
                      if (c.artista.isNotEmpty)
                        Text(c.artista,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12.5, color: C.texto2, height: 1.25)),
                    ]),
                  ),
                  const SizedBox(width: 8),
                  if (sonando || cargando)
                    IconButton(
                      tooltip: 'Silenciar',
                      onPressed: _silenciar,
                      style: IconButton.styleFrom(backgroundColor: Colors.white.withValues(alpha: 0.08)),
                      icon: cargando
                          ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: claro))
                          : const Icon(Icons.volume_off_rounded, size: 20),
                    )
                  else if (widget.propio)
                    IconButton(
                      tooltip: 'Escuchar el tramo',
                      onPressed: _escuchar,
                      style: IconButton.styleFrom(backgroundColor: tono, foregroundColor: _sobre(tono)),
                      icon: const Icon(Icons.play_arrow_rounded),
                    )
                  else
                    Tooltip(
                      message: 'Escuchar su canción',
                      child: Material(
                        color: tono,
                        shape: const StadiumBorder(),
                        child: InkWell(
                          customBorder: const StadiumBorder(),
                          onTap: _escuchar,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(10, 9, 14, 9),
                            child: Row(mainAxisSize: MainAxisSize.min, children: [
                              Icon(Icons.play_arrow_rounded, size: 18, color: _sobre(tono)),
                              const SizedBox(width: 4),
                              Text('Escuchar',
                                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: _sobre(tono))),
                            ]),
                          ),
                        ),
                      ),
                    ),
                  if (widget.propio)
                    IconButton(
                      tooltip: 'Cambiar mi canción',
                      onPressed: () => BeneficiosDonadorPagina.abrir(context),
                      icon: const Icon(Icons.edit_outlined, size: 20, color: C.texto2),
                    ),
                ]),
              ),
              // cuánto del tramo ya sonó
              if (_frag != null)
                ValueListenableBuilder<double>(
                  valueListenable: _frag!.avance,
                  builder: (_, v, _) => AnimatedOpacity(
                    duration: Mov.normal,
                    opacity: sonando ? 1 : 0,
                    child: LinearProgressIndicator(
                      value: v,
                      minHeight: 2,
                      backgroundColor: Colors.transparent,
                      color: claro,
                    ),
                  ),
                ),
            ]),
          ),
        ),
        if (_ofrecerApagar)
          Padding(
            padding: const EdgeInsets.only(left: 12, top: 2),
            child: Row(children: [
              const Expanded(
                child: Text('¿Prefieres que no suenen solas al abrir perfiles?',
                    style: TextStyle(fontSize: 12, color: C.texto3)),
              ),
              TextButton(onPressed: _noVolverASonar, child: const Text('No volver a sonar')),
            ]),
          ),
      ]),
    );
  }

  static Color _sobre(Color c) => c.computeLuminance() > 0.45 ? const Color(0xFF101114) : Colors.white;
}

/// La carátula redonda, que gira despacio mientras suena.
class _Disco extends StatelessWidget {
  const _Disco({required this.url, this.girar});
  final String url;
  final Animation<double>? girar;

  @override
  Widget build(BuildContext context) {
    final p = Portada(url: url, lado: 44, circulo: true);
    final g = girar;
    if (g == null || (MediaQuery.maybeDisableAnimationsOf(context) ?? false)) return p;
    return AnimatedBuilder(
      animation: g,
      builder: (_, hijo) => Transform.rotate(angle: g.value * 2 * math.pi / 6, child: hijo),
      child: p,
    );
  }
}

/// Tres barras que suben y bajan mientras suena.
class _Barras extends StatelessWidget {
  const _Barras({required this.animacion, required this.color});
  final Animation<double> animacion;
  final Color color;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: animacion,
        builder: (_, _) => SizedBox(
          width: 14,
          height: 11,
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (var i = 0; i < 3; i++) ...[
              if (i > 0) const SizedBox(width: 1.5),
              Container(
                width: 3.5,
                height: 3 + 8 * (0.5 + 0.5 * math.sin((animacion.value + i * 0.33) * 2 * math.pi)).abs(),
                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(1.5)),
              ),
            ],
          ]),
        ),
      );
}

// =============================================================== el ajuste del visitante

/// «Reproducir canciones de perfiles» (Ajustes): encendido por defecto.
class AjusteCancionesPerfiles extends StatefulWidget {
  const AjusteCancionesPerfiles({super.key});

  @override
  State<AjusteCancionesPerfiles> createState() => _AjusteCancionesPerfilesState();
}

class _AjusteCancionesPerfilesState extends State<AjusteCancionesPerfiles> {
  @override
  void initState() {
    super.initState();
    unawaited(CancionesDePerfiles.leer());
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([CancionesDePerfiles.encendido, Ahorro.i]),
        builder: (context, _) => SwitchListTile.adaptive(
          title: const Text('Reproducir canciones de perfiles'),
          subtitle: Text(
              Ahorro.i.activo && CancionesDePerfiles.encendido.value
                  ? 'Con el ahorro de batería y datos puesto no suenan solas; puedes escucharlas con su botón'
                  : 'Al abrir el perfil de un donador suena su canción, suave, si no estás escuchando nada',
              style: estiloSecundario),
          value: CancionesDePerfiles.encendido.value,
          onChanged: (v) => unawaited(CancionesDePerfiles.poner(v)),
        ),
      );
}

// =============================================================== en «Beneficios de donador»

/// «Canción de tu perfil»: elegir la canción (YouTube o Comunidad), mover el tramo sobre la cinta, elegir
/// cuánto dura (hasta 30 s), escucharlo y guardarlo. Sin beneficios se puede elegir y escuchar, pero guardar
/// tiene candado.
class SeccionCancionPerfil extends StatefulWidget {
  const SeccionCancionPerfil({super.key, required this.alBloqueado, this.fragmento, this.elegir});

  final VoidCallback alBloqueado;

  /// Para las pruebas.
  final FragmentoPerfil? fragmento;
  final Future<Json?> Function(BuildContext context)? elegir;

  @override
  State<SeccionCancionPerfil> createState() => _SeccionCancionPerfilState();
}

class _SeccionCancionPerfilState extends State<SeccionCancionPerfil> {
  final _mia = MiCancionPerfil.i;
  CancionPerfil? _borrador;
  int _duracion = 0;
  bool _guardando = false;
  FragmentoPerfil? _frag;

  @override
  void initState() {
    super.initState();
    _mia.addListener(_alCambiar);
    _borrador = _mia.cancion;
    WidgetsBinding.instance.addPostFrameCallback((_) => _cargar());
  }

  @override
  void dispose() {
    _mia.removeListener(_alCambiar);
    _frag?.estado.removeListener(_repintar);
    _frag?.soltar();
    super.dispose();
  }

  void _repintar() {
    if (mounted) setState(() {});
  }

  void _alCambiar() {
    if (!mounted || _guardando) return;
    // lo que llega del servidor reemplaza lo elegido solo si no se está probando otra cosa
    if (_borrador == null || _borrador == _mia.cancion || !Premium.i.activo) {
      setState(() => _borrador = Premium.i.activo ? _mia.cancion : (_borrador ?? _mia.cancion));
    }
  }

  Future<void> _cargar() async {
    Social? s;
    var cuenta = '';
    try {
      s = socialDe(context);
      cuenta = Caudal.leer(context).cuenta.id;
    } catch (_) {}
    await _mia.cargar(cuenta, s);
    if (mounted) setState(() => _borrador ??= _mia.cancion);
  }

  void _aviso(String t) {
    try {
      Caudal.leer(context).avisar(t);
    } catch (_) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t)));
    }
  }

  int get _total {
    final b = _borrador;
    if (_duracion > 0) return _duracion;
    final d = b?.cancion['duracion'];
    final n = d is num ? d.toInt() : 0;
    if (n > 0) return n;
    return math.max(240, (b?.inicio ?? 0) + CancionPerfil.largoMaximo + 60);
  }

  Future<void> _elegir() async {
    unawaited(_frag?.callar());
    final p = widget.elegir != null ? await widget.elegir!(context) : await _hojaElegir();
    if (p == null || !mounted) return;
    final limpia = CancionPerfil.cancionDe(p, conExtras: true);
    if (limpia == null) {
      return _aviso('Esa canción está en tu teléfono y nadie más la podría oír. Elige una de YouTube o de la Comunidad.');
    }
    final d = p['duracion'];
    var dur = d is num ? d.toInt() : int.tryParse('${d ?? ''}') ?? 0;
    if (dur > 100000) dur ~/= 1000; // venía en milisegundos
    setState(() {
      _duracion = dur;
      // por defecto, el tramo empieza a un tercio (suele ser el estribillo) y dura 20 s
      final inicio = dur > 60 ? (dur / 3).round() : 0;
      _borrador = CancionPerfil(cancion: limpia, inicio: inicio, largo: CancionPerfil.largoPorDefecto);
    });
  }

  Future<Json?> _hojaElegir() async {
    final donde = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      backgroundColor: C.superficie,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(Esp.xl, 0, Esp.xl, Esp.m),
            child: Text('Una canción que se pueda escuchar en línea. Las de tu teléfono no sirven: nadie más las podría oír.',
                textAlign: TextAlign.center, style: EstiloPremium.descripcion),
          ),
          ListTile(
            leading: const Icon(Icons.search_rounded),
            title: const Text('Buscar una canción'),
            subtitle: const Text('Lo que suena, tus me gusta o el buscador', style: estiloSecundario),
            onTap: () => Navigator.of(c).pop('buscar'),
          ),
          ListTile(
            leading: const Icon(Icons.groups_2_outlined),
            title: const Text('De la Comunidad de Caudal'),
            subtitle: const Text('Canciones que subió la gente', style: estiloSecundario),
            onTap: () => Navigator.of(c).pop('comunidad'),
          ),
          const SizedBox(height: Esp.s),
        ]),
      ),
    );
    if (donde == null || !mounted) return null;
    if (donde == 'buscar') return elegirCancion(context, titulo: 'La canción de tu perfil');
    final s = socialDe(context);
    if (s == null) {
      _aviso(textoSinConexion(context));
      return null;
    }
    return showModalBottomSheet<Json>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      useRootNavigator: true,
      backgroundColor: C.panel,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => HojaCancionComunidad(social: s),
    );
  }

  Future<void> _escuchar() async {
    final b = _borrador;
    if (b == null) return;
    final f = _frag ??= (widget.fragmento ?? fragmentoPerfilDe(context))?..estado.addListener(_repintar);
    if (f == null) return _aviso('Aquí no se puede escuchar el tramo. Pruébalo desde la app del teléfono o de la PC.');
    if (f.estado.value != EstadoFragmento.parado) return f.callar();
    final ok = await f.sonar(b, aunqueSuene: true);
    if (!ok && mounted && f.estado.value == EstadoFragmento.parado) {
      _aviso('No se pudo escuchar ahora. Revisa tu internet e inténtalo otra vez.');
    }
  }

  Future<void> _guardar(CancionPerfil? c) async {
    if (!Premium.i.activo) return widget.alBloqueado();
    Social? s;
    try {
      s = socialDe(context);
    } catch (_) {}
    if (s == null) return _aviso(textoSinConexion(context));
    setState(() => _guardando = true);
    var bien = false;
    try {
      await _mia.guardar(s, c);
      bien = true;
      _aviso(c == null ? 'Quitaste la canción de tu perfil.' : 'Listo: tu canción ya suena en tu perfil.');
      CancionPerfil.olvidar();
    } on ErrorNube catch (e) {
      _aviso(e.mensaje);
    } finally {
      if (mounted) {
        setState(() {
          _guardando = false;
          if (bien) _borrador = c;
        });
      }
    }
  }

  void _mover(CancionPerfil c) {
    if (_frag?.estado.value != EstadoFragmento.parado) unawaited(_frag?.callar(suave: false));
    setState(() => _borrador = c);
  }

  @override
  Widget build(BuildContext context) {
    final b = _borrador;
    final activo = Premium.i.activo;
    if (b == null) {
      return TarjetaPremium(
        alTocar: _elegir,
        child: Row(children: [
          const IconoPremium(Icons.queue_music_rounded),
          const SizedBox(width: Esp.m),
          const Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Elegir la canción', style: EstiloPremium.titulo),
              SizedBox(height: 3),
              Text('De YouTube o de la Comunidad. Luego eliges el tramo.', style: EstiloPremium.descripcion),
            ]),
          ),
          if (!activo) const Icon(Icons.lock_rounded, size: 16, color: C.texto3) else const Icon(Icons.chevron_right_rounded),
        ]),
      );
    }
    final cambiado = b != _mia.cancion;
    final suena = _frag?.estado.value ?? EstadoFragmento.parado;
    final total = math.max(_total, b.inicio + b.largo);
    return TarjetaPremium(
      resaltada: activo && !cambiado,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Portada(url: b.miniatura, lado: 48, radio: 10),
          const SizedBox(width: Esp.m),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(b.titulo.isEmpty ? 'Una canción' : b.titulo,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: EstiloPremium.titulo),
              Text(
                  [if (b.artista.isNotEmpty) b.artista, if (b.deComunidad) 'Comunidad'].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: EstiloPremium.descripcion),
            ]),
          ),
          IconButton(tooltip: 'Cambiar la canción', onPressed: _guardando ? null : _elegir, icon: const Icon(Icons.swap_horiz_rounded)),
          if (_mia.cancion != null)
            IconButton(
              tooltip: 'Quitar la canción de tu perfil',
              onPressed: _guardando ? null : () => _guardar(null),
              icon: const Icon(Icons.delete_outline_rounded, color: C.texto2),
            ),
        ]),
        const SizedBox(height: Esp.l),
        Text('Empieza en ${_mmss(b.inicio)} · suena ${b.largo} s', style: EstiloPremium.etiqueta),
        const SizedBox(height: Esp.s),
        CintaTramo(
          semilla: b.videoId.isNotEmpty ? b.videoId : b.subidaId,
          total: total,
          inicio: b.inicio,
          largo: b.largo,
          avance: _frag?.avance,
          sonando: suena == EstadoFragmento.sonando,
          alMover: (i) => _mover(CancionPerfil(cancion: b.cancion, inicio: i, largo: b.largo)),
        ),
        const SizedBox(height: Esp.m),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final l in const [10, 15, 20, 30])
            ChoiceChip(
              label: Text('$l s'),
              selected: b.largo == l,
              onSelected: (_) => _mover(CancionPerfil(
                  cancion: b.cancion, inicio: math.min(b.inicio, math.max(0, total - l)), largo: l)),
            ),
        ]),
        const SizedBox(height: Esp.l),
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
            onPressed: _escuchar,
            icon: suena == EstadoFragmento.cargando
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : Icon(suena == EstadoFragmento.sonando ? Icons.stop_rounded : Icons.play_arrow_rounded, size: 18),
            label: Text(suena == EstadoFragmento.parado ? 'Escuchar el tramo' : 'Parar'),
            ),
          ),
          if (cambiado) ...[
            const SizedBox(width: Esp.s),
            Expanded(
              child: FilledButton.icon(
                onPressed: _guardando ? null : () => _guardar(b),
                icon: Icon(activo ? Icons.check_rounded : Icons.lock_rounded, size: 18),
                label: Text(_guardando ? 'Guardando…' : 'Guardar'),
              ),
            ),
          ],
        ]),
      ]),
    );
  }
}

/// La cinta del tramo: la canción entera como una fila de barras (una onda dibujada, siempre la misma para
/// la misma canción) y, encima, la ventana del tramo que se arrastra. Mientras suena, la ventana se llena.
class CintaTramo extends StatelessWidget {
  const CintaTramo({
    super.key,
    required this.semilla,
    required this.total,
    required this.inicio,
    required this.largo,
    required this.alMover,
    this.avance,
    this.sonando = false,
  });

  final String semilla;
  final int total, inicio, largo;
  final ValueChanged<int> alMover;
  final ValueListenable<double>? avance;
  final bool sonando;

  static final ValueNotifier<double> _quieto = ValueNotifier(0);

  int _limite() => math.max(0, total - largo);

  @override
  Widget build(BuildContext context) {
    final maximo = _limite();
    return Semantics(
      slider: true,
      label: 'Dónde empieza el tramo',
      value: _mmss(inicio),
      increasedValue: _mmss(math.min(maximo, inicio + 5)),
      decreasedValue: _mmss(math.max(0, inicio - 5)),
      onIncrease: () => alMover(math.min(maximo, inicio + 5)),
      onDecrease: () => alMover(math.max(0, inicio - 5)),
      child: LayoutBuilder(builder: (context, caja) {
        final ancho = caja.maxWidth;
        int aSegundo(double x) => ((x / ancho) * total - largo / 2).round().clamp(0, maximo);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => alMover(aSegundo(d.localPosition.dx)),
          onHorizontalDragUpdate: (d) => alMover(aSegundo(d.localPosition.dx)),
          child: SizedBox(
            height: 56,
            width: ancho,
            child: ValueListenableBuilder<double>(
              valueListenable: avance ?? _quieto,
              builder: (_, v, _) => CustomPaint(
                painter: _PintorCinta(
                  semilla: semilla,
                  desde: inicio / total,
                  hasta: (inicio + largo) / total,
                  avance: sonando ? v : 0,
                  acento: C.acento,
                  apagado: C.superficie3,
                ),
              ),
            ),
          ),
        );
      }),
    );
  }
}

class _PintorCinta extends CustomPainter {
  _PintorCinta({
    required this.semilla,
    required this.desde,
    required this.hasta,
    required this.avance,
    required this.acento,
    required this.apagado,
  });

  final String semilla;
  final double desde, hasta, avance;
  final Color acento, apagado;

  @override
  void paint(Canvas canvas, Size s) {
    const barras = 64;
    final paso = s.width / barras;
    final r = math.Random(semilla.hashCode);
    final lleno = desde + (hasta - desde) * avance;
    final p = Paint()..strokeCap = StrokeCap.round;
    // la ventana del tramo
    final ventana = RRect.fromLTRBR(desde * s.width - 2, 0, hasta * s.width + 2, s.height, const Radius.circular(10));
    canvas.drawRRect(ventana, Paint()..color = acento.withValues(alpha: 0.12));
    for (var i = 0; i < barras; i++) {
      final x = (i + 0.5) * paso;
      final t = x / s.width;
      // una forma de canción: más suave al principio y al final, con picos al medio
      final forma = 0.35 + 0.65 * math.sin(math.pi * t);
      final alto = (0.25 + 0.75 * r.nextDouble()) * forma * (s.height - 14);
      final dentro = t >= desde && t <= hasta;
      p
        ..strokeWidth = math.max(2, paso * 0.5)
        ..color = dentro ? (t <= lleno && avance > 0 ? acento : acento.withValues(alpha: 0.7)) : apagado;
      canvas.drawLine(Offset(x, s.height / 2 - alto / 2), Offset(x, s.height / 2 + alto / 2), p);
    }
    canvas.drawRRect(
        ventana,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = acento);
  }

  @override
  bool shouldRepaint(_PintorCinta o) =>
      o.desde != desde || o.hasta != hasta || o.avance != avance || o.semilla != semilla || o.acento != acento;
}

/// Buscar una canción de la Comunidad (las publicadas). Devuelve la pista elegida.
class HojaCancionComunidad extends StatefulWidget {
  const HojaCancionComunidad({super.key, required this.social});
  final Social social;

  @override
  State<HojaCancionComunidad> createState() => _HojaCancionComunidadState();
}

class _HojaCancionComunidadState extends State<HojaCancionComunidad> {
  final _texto = TextEditingController();
  Timer? _espera;
  List<Subida> _lista = const [];
  bool _cargando = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_buscar());
  }

  @override
  void dispose() {
    _espera?.cancel();
    _texto.dispose();
    super.dispose();
  }

  Future<void> _buscar() async {
    final q = _texto.text;
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      final l = await widget.social.explorarSubidas(busqueda: q, limite: 40);
      if (!mounted || q != _texto.text) return;
      setState(() => _lista = [for (final s in l) if (s.publicada) s]);
    } on SinConexion {
      if (mounted) setState(() => _error = 'Sin internet: no se pudo buscar.');
    } catch (_) {
      if (mounted) setState(() => _error = 'No se pudo buscar ahora. Inténtalo otra vez.');
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.8,
      child: Column(children: [
        const SizedBox(height: Esp.m),
        const Text('Canciones de la Comunidad', style: EstiloPremium.seccion),
        Padding(
          padding: const EdgeInsets.all(Esp.lado),
          child: TextField(
            controller: _texto,
            textInputAction: TextInputAction.search,
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Título o artista'),
            onChanged: (_) {
              _espera?.cancel();
              _espera = Timer(const Duration(milliseconds: 400), () => unawaited(_buscar()));
            },
          ),
        ),
        Expanded(
          child: _cargando && _lista.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? Center(child: Text(_error!, style: EstiloPremium.descripcion))
                  : _lista.isEmpty
                      ? const Center(child: Text('No hay canciones con ese nombre.', style: EstiloPremium.descripcion))
                      : ListView.builder(
                          itemCount: _lista.length,
                          itemBuilder: (_, i) {
                            final s = _lista[i];
                            return ListTile(
                              leading: Portada(url: s.urlPortada, lado: 44, radio: 8),
                              title: Text(s.tituloVisible, maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Text(s.linea.isEmpty ? '@${s.usuario}' : s.linea,
                                  maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
                              onTap: () => Navigator.of(context).pop(s.comoPista()),
                            );
                          },
                        ),
        ),
      ]),
    );
  }
}
