import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/material.dart';

import '../../nucleo/coleccion.dart' show Json;
import '../../nucleo/dedicatorias.dart';
import '../../nucleo/juegos_musicales.dart';
import '../../nucleo/streams.dart' show Fuente;
import '../../reproduccion/jugador.dart';
import '../../reproduccion/reproductor.dart';
import '../premium/dedicatoria_ui.dart' show controlDeReproductor;
import '../servicios.dart';
import '../tema.dart';
import 'adivina_pagina.dart';
import 'duelos_pagina.dart';
import 'retos_escucha_pagina.dart';

/// «Jugar»: la puerta a los tres juegos musicales de la Comunidad (Adivina la canción, Duelos de
/// canciones y Retos de escucha), con lo que espera tu turno y tus insignias.

// ============================================================ lo común de los juegos

/// El color de cada juego (sobre el fondo oscuro de siempre de Caudal).
class ColorJuego {
  ColorJuego._();
  static const adivina = Color(0xFFFF5FA2); // rosa chicle: el del oído
  static const adivinaHondo = Color(0xFF7A1E4C);
  static const duelosA = Color(0xFFFFB020); // ámbar: la de arriba
  static const duelosB = Color(0xFF8C6CFF); // violeta: la de abajo
  static const retos = Color(0xFF2BD576); // verde: el progreso
  static const retosHondo = Color(0xFF0C4A2C);
}

/// La API de los juegos con la sesión de la cuenta abierta (null si no hay cuenta).
JuegosApi? juegosApiDe(BuildContext context) {
  try {
    final s = Caudal.leer(context).cuenta.sesion;
    if (s == null || s.acceso.isEmpty) return null;
    return JuegosApi.de(s);
  } catch (_) {
    return null;
  }
}

/// Lo que hace falta para sonar un fragmento en los juegos (en las pruebas se cambia por uno falso).
abstract class FragmentoJuego {
  /// Suena [pista] desde [inicio] durante [largo] y se calla sola (volviendo a lo que sonaba). Llama a
  /// [alEmpezar] cuando de verdad empieza a sonar. Devuelve si llegó a sonar. Nunca lanza.
  Future<bool> sonar(Json pista, int inicio, Duration largo, {VoidCallback? alEmpezar});

  /// Corta lo que esté sonando del juego y devuelve lo de antes.
  void parar();
}

/// El de verdad: un motor de sonido APARTE del reproductor de Caudal (como el tono del despertador).
///
/// Así el fragmento no pasa por el reproductor: no sale con su título ni su carátula en la notificación,
/// la pantalla de bloqueo ni los controles multimedia (eso regalaría la respuesta de «Adivina la
/// canción»), no entra al historial de escuchas, ni a «Escuchando ahora», ni a los logros, ni a los
/// retos de escucha. La música que sonaba se pausa al empezar y vuelve a sonar al salir ([parar]).
class FragmentoAparte implements FragmentoJuego {
  FragmentoAparte({
    required this.resolver,
    required this.crearMotor,
    required this.musicaSonando,
    required this.pausarMusica,
    required this.reanudarMusica,
    this.esperaMaxima = const Duration(seconds: 15),
  });

  /// El enlace de sonido de un video (solo audio).
  final Future<Fuente> Function(String videoId) resolver;
  final Jugador Function() crearMotor;
  final bool Function() musicaSonando;
  final Future<void> Function() pausarMusica;
  final Future<void> Function() reanudarMusica;
  final Duration esperaMaxima;

  Jugador? _motor;
  int _gen = 0;
  bool _pausamos = false;

  /// El de la app. Null en la web: allí el único que suena canciones de YouTube es el reproductor
  /// principal, que enseñaría la canción.
  static FragmentoJuego? de(BuildContext context) {
    if (kIsWeb) return null;
    try {
      final s = Caudal.leer(context);
      final r = s.reproductor;
      return FragmentoAparte(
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

  @visibleForTesting
  Jugador? get motor => _motor;

  @override
  Future<bool> sonar(Json pista, int inicio, Duration largo, {VoidCallback? alEmpezar}) async {
    final gen = ++_gen;
    final vid = '${pista['video_id'] ?? ''}';
    if (vid.isEmpty) return false;
    try {
      // lo que sonaba se calla (una sola vez: vuelve al salir del juego)
      if (!_pausamos && musicaSonando()) {
        _pausamos = true;
        await pausarMusica();
      }
      final m = _motor ??= crearMotor();
      await m.pause();
      final fuente = await resolver(vid).timeout(esperaMaxima);
      if (gen != _gen) return false;
      await m.open(fuente, inicio: Duration(seconds: inicio < 0 ? 0 : inicio), play: true);
      var esperado = Duration.zero;
      const paso = Duration(milliseconds: 100);
      while (!m.state.playing) {
        if (gen != _gen || esperado >= esperaMaxima) return false;
        await Future<void>.delayed(paso);
        esperado += paso;
      }
      if (gen != _gen) return false;
      alEmpezar?.call();
      var sonado = Duration.zero;
      while (sonado < largo) {
        await Future<void>.delayed(paso);
        sonado += paso;
        if (gen != _gen) return true;
      }
      if (gen == _gen) await m.pause();
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  void parar() {
    _gen++;
    final m = _motor;
    _motor = null;
    if (m != null) {
      unawaited(() async {
        try {
          await m.stop();
          await m.dispose();
        } catch (_) {}
      }());
    }
    if (_pausamos) {
      _pausamos = false;
      unawaited(reanudarMusica().catchError((_) {}));
    }
  }
}

/// El fragmento con el reproductor principal (solo para los duelos en la web, donde no hay motor aparte
/// que suene YouTube): ahí la canción ya se ve en pantalla, así que no delata nada.
class FragmentoReproductor implements FragmentoJuego {
  FragmentoReproductor(this.reproductor);
  final Reproductor reproductor;
  SonarFragmento? _s;

  static FragmentoJuego? de(BuildContext context) {
    try {
      return FragmentoReproductor(Caudal.leer(context).reproductor);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> sonar(Json pista, int inicio, Duration largo, {VoidCallback? alEmpezar}) async {
    _s?.cancelar();
    final s = _s = SonarFragmento(controlDeReproductor(reproductor), largo: largo);
    final mia = '${pista['clave'] ?? 'yt:${pista['video_id']}'}';
    var avisado = false;
    var listo = false;
    final tramo = s.sonarTramo(pista, inicio: inicio, duracion: largo).whenComplete(() => listo = true);
    // avisar en cuanto suena de verdad (ya en su segundo)
    unawaited(() async {
      while (!listo && !avisado) {
        await Future<void>.delayed(const Duration(milliseconds: 150));
        final a = reproductor.actual;
        if (reproductor.estado == EstadoRepro.sonando && '${a?['clave'] ?? ''}' == mia) {
          // dejar que llegue al segundo del fragmento
          await Future<void>.delayed(const Duration(milliseconds: 300));
          if (!listo && identical(_s, s)) {
            avisado = true;
            alEmpezar?.call();
          }
        }
      }
    }());
    final ok = await tramo;
    if (!avisado && ok && identical(_s, s)) {
      avisado = true;
      alEmpezar?.call();
    }
    return ok;
  }

  @override
  void parar() {
    _s?.terminar();
    _s = null;
  }
}

/// Un aviso corto abajo (con Caudal si está; si no, con el ScaffoldMessenger).
void avisoJuego(BuildContext context, String t) {
  try {
    Caudal.leer(context).avisar(t);
  } catch (_) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t)));
  }
}

/// Barras de ecualizador que bailan (el «oído» de Adivina). Quietas si el sistema pide menos movimiento.
class BarrasOido extends StatefulWidget {
  const BarrasOido({super.key, this.color = ColorJuego.adivina, this.alto = 28, this.barras = 5, this.activo = true});
  final Color color;
  final double alto;
  final int barras;
  final bool activo;

  @override
  State<BarrasOido> createState() => _BarrasOidoState();
}

class _BarrasOidoState extends State<BarrasOido> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _mover();
  }

  @override
  void didUpdateWidget(BarrasOido viejo) {
    super.didUpdateWidget(viejo);
    _mover();
  }

  void _mover() {
    final quieto = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (widget.activo && !quieto) {
      if (!_c.isAnimating) _c.repeat();
    } else {
      _c.stop();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (_, _) => Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (var i = 0; i < widget.barras; i++)
            Container(
              width: widget.alto / 6,
              margin: EdgeInsets.symmetric(horizontal: widget.alto / 24),
              height: widget.alto *
                  (widget.activo
                      ? 0.3 + 0.7 * (0.5 + 0.5 * math.sin(_c.value * 2 * math.pi * (1 + i % 3) + i * 1.7)).abs()
                      : 0.35 + 0.12 * (i % 3)),
              decoration: BoxDecoration(color: widget.color, borderRadius: BorderRadius.circular(widget.alto / 12)),
            ),
        ]),
      );
}

/// Una insignia de juego: medalla redonda con el color del juego.
class MedallaJuego extends StatelessWidget {
  const MedallaJuego({super.key, required this.insignia, this.lado = 44});
  final InsigniaJuego insignia;
  final double lado;

  static Color colorDe(String juego) => switch (juego) {
        'adivina' => ColorJuego.adivina,
        'duelos' => ColorJuego.duelosA,
        _ => ColorJuego.retos,
      };

  static IconData iconoDe(String clave) {
    if (clave.startsWith('adivina_podio')) return Icons.emoji_events_rounded;
    if (clave.startsWith('adivina_rayo')) return Icons.bolt_rounded;
    if (clave.startsWith('adivina_racha')) return Icons.local_fire_department_rounded;
    if (clave.startsWith('adivina_perfecta')) return Icons.hearing_rounded;
    if (clave.startsWith('adivina_duelos')) return Icons.shield_rounded;
    if (clave.startsWith('adivina')) return Icons.music_note_rounded;
    if (clave.startsWith('duelos_ojo')) return Icons.visibility_rounded;
    if (clave.startsWith('duelos')) return Icons.gavel_rounded;
    return Icons.verified_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final c = colorDe(insignia.juego);
    return Tooltip(
      message: insignia.detalle.isEmpty ? insignia.titulo : '${insignia.titulo}: ${insignia.detalle}',
      child: Container(
        width: lado,
        height: lado,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(colors: [c.withValues(alpha: 0.55), c.withValues(alpha: 0.12)]),
          border: Border.all(color: c, width: 2),
        ),
        child: Icon(iconoDe(insignia.clave), color: Colors.white, size: lado * 0.5),
      ),
    );
  }
}

/// La fila de insignias de los juegos (con su nombre debajo).
class VitrinaJuegos extends StatelessWidget {
  const VitrinaJuegos({super.key, required this.insignias});
  final List<InsigniaJuego> insignias;

  @override
  Widget build(BuildContext context) {
    if (insignias.isEmpty) {
      return const Text('Todavía no tienes insignias de los juegos. Juega una partida y gana la primera.',
          style: estiloSecundario);
    }
    return SizedBox(
      height: 92,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: insignias.length,
        separatorBuilder: (_, _) => const SizedBox(width: Esp.m),
        itemBuilder: (_, i) => SizedBox(
          width: 76,
          child: Column(children: [
            MedallaJuego(insignia: insignias[i], lado: 52),
            const SizedBox(height: 6),
            Text(insignias[i].titulo, maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, height: 1.15)),
          ]),
        ),
      ),
    );
  }
}

// ============================================================ la página

class JugarPagina extends StatefulWidget {
  const JugarPagina({super.key, this.api, this.fragmento});

  /// Para las pruebas (en la app se usa la sesión de la cuenta).
  final JuegosApi? api;
  final FragmentoJuego? fragmento;

  @override
  State<JugarPagina> createState() => _JugarPaginaState();
}

class _JugarPaginaState extends State<JugarPagina> {
  JuegosApi? _api;
  bool _listo = false;
  PendientesJuegos _pend = const PendientesJuegos();
  SemanaDuelos? _duelos;
  SemanaRetos? _retos;
  List<InsigniaJuego> _insignias = const [];
  bool _cargando = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_listo) return;
    _listo = true;
    _api = widget.api ?? juegosApiDe(context);
    Future.microtask(_cargar);
  }

  Future<void> _cargar() async {
    final api = _api;
    if (api == null) {
      if (mounted) setState(() => _cargando = false);
      return;
    }
    setState(() => _cargando = true);
    Future<T?> suave<T>(Future<T> f) async {
      try {
        return await f;
      } catch (_) {
        return null;
      }
    }

    final fp = suave(api.pendientes());
    final fd = suave(api.duelos());
    final fr = suave(api.retos());
    final fi = suave(api.misInsignias());
    final pend = await fp, duelos = await fd, retos = await fr, ins = await fi;
    if (!mounted) return;
    setState(() {
      _pend = pend ?? const PendientesJuegos();
      _duelos = duelos;
      _retos = retos;
      _insignias = ins ?? const [];
      _cargando = false;
    });
  }

  Future<void> _abrir(Widget p) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => p));
    if (mounted) unawaited(_cargar());
  }

  @override
  Widget build(BuildContext context) {
    final api = _api;
    return Scaffold(
      backgroundColor: C.fondo,
      appBar: AppBar(title: const Text('Jugar'), backgroundColor: C.fondo),
      body: api == null && !_cargando
          ? const _SinCuenta()
          : RefreshIndicator(
              onRefresh: _cargar,
              child: ListView(padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.xs, Esp.lado, 40), children: [
                const Text('Tu oído contra todos', style: estiloTituloPagina),
                const SizedBox(height: Esp.xs),
                const Text('Adivina canciones, decide los duelos de la semana y cumple tus retos.', style: estiloSecundario),
                const SizedBox(height: Esp.xl),
                _TarjetaJuego(
                  titulo: 'Adivina la canción',
                  detalle: _pend.total > 0
                      ? (_pend.total == 1 ? '1 partida espera tu turno' : '${_pend.total} partidas esperan tu turno')
                      : '5 segundos, 4 opciones. ¿Cuál suena?',
                  color: ColorJuego.adivina,
                  globo: _pend.total,
                  dibujo: const BarrasOido(alto: 44),
                  alTocar: () => _abrir(AdivinaPagina(api: widget.api, fragmento: widget.fragmento)),
                ),
                const SizedBox(height: Esp.m),
                _TarjetaJuego(
                  titulo: 'Duelos de canciones',
                  detalle: _textoDuelos(),
                  color: ColorJuego.duelosA,
                  colorB: ColorJuego.duelosB,
                  globo: _duelos?.porVotar ?? 0,
                  dibujo: const _Versus(),
                  alTocar: () => _abrir(DuelosPagina(api: widget.api, fragmento: widget.fragmento)),
                ),
                const SizedBox(height: Esp.m),
                _TarjetaJuego(
                  titulo: 'Retos de escucha',
                  detalle: _retos == null || _retos!.retos.isEmpty
                      ? 'Cuatro retos nuevos cada lunes'
                      : _retos!.completa
                          ? '¡Semana completa! El lunes llegan más'
                          : '${_retos!.hechos} de ${_retos!.retos.length} retos de esta semana',
                  color: ColorJuego.retos,
                  dibujo: _AnilloRetos(fraccion: _retos == null || _retos!.retos.isEmpty ? 0 : _retos!.hechos / _retos!.retos.length),
                  alTocar: () => _abrir(RetosEscuchaPagina(api: widget.api)),
                ),
                const SizedBox(height: Esp.entreSecciones),
                const Text('Tus insignias', style: estiloTituloSeccion),
                const SizedBox(height: Esp.m),
                if (_cargando && _insignias.isEmpty)
                  const SizedBox(height: 92, child: Center(child: CircularProgressIndicator()))
                else
                  VitrinaJuegos(insignias: _insignias),
              ]),
            ),
    );
  }

  String _textoDuelos() {
    final d = _duelos;
    if (d == null || !d.existe) return 'Dos canciones, un voto. Gana la que más gusta.';
    if (d.cerrado || d.ronda == null) {
      final c = d.campeona;
      return c == null ? 'El torneo de esta semana terminó' : 'Campeona: ${c.titulo}';
    }
    final falta = d.porVotar;
    return '${nombreRonda(d.ronda!)} · ${falta == 0 ? 'ya votaste en todos' : falta == 1 ? 'te falta 1 voto' : 'te faltan $falta votos'}';
  }
}

class _SinCuenta extends StatelessWidget {
  const _SinCuenta();
  @override
  Widget build(BuildContext context) => const Center(
        child: Padding(
          padding: EdgeInsets.all(Esp.xl),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.lock_outline_rounded, size: 48, color: C.texto3),
            SizedBox(height: Esp.m),
            Text('Entra con tu cuenta', style: estiloTituloSeccion, textAlign: TextAlign.center),
            SizedBox(height: Esp.s),
            Text('Los juegos son parte de la Comunidad: necesitas tu cuenta para jugar, votar y ganar insignias.',
                style: estiloSecundario, textAlign: TextAlign.center),
          ]),
        ),
      );
}

class _TarjetaJuego extends StatelessWidget {
  const _TarjetaJuego({required this.titulo, required this.detalle, required this.color, required this.dibujo,
      required this.alTocar, this.colorB, this.globo = 0});
  final String titulo, detalle;
  final Color color;
  final Color? colorB;
  final Widget dibujo;
  final VoidCallback alTocar;
  final int globo;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: titulo,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(22),
            onTap: alTocar,
            child: Ink(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(22),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [color.withValues(alpha: 0.26), (colorB ?? color).withValues(alpha: 0.08), C.superficie],
                  stops: const [0, 0.55, 1],
                ),
                border: Border.all(color: color.withValues(alpha: 0.35)),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 18, 14, 18),
                child: Row(children: [
                  SizedBox(width: 64, height: 56, child: Center(child: dibujo)),
                  const SizedBox(width: Esp.l),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(titulo, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900, letterSpacing: -0.3)),
                      const SizedBox(height: 3),
                      Text(detalle, style: const TextStyle(fontSize: 13, color: C.texto2, height: 1.3)),
                    ]),
                  ),
                  if (globo > 0)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(20)),
                      child: Text('$globo', style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w900)),
                    )
                  else
                    const Icon(Icons.chevron_right_rounded, color: C.texto3),
                ]),
              ),
            ),
          ),
        ),
      );
}

/// Dos discos encontrados: el dibujo de los duelos.
class _Versus extends StatelessWidget {
  const _Versus();
  @override
  Widget build(BuildContext context) => SizedBox(
        width: 60,
        height: 46,
        child: Stack(children: [
          Positioned(left: 0, top: 0, child: _disco(ColorJuego.duelosA)),
          Positioned(right: 0, bottom: 0, child: _disco(ColorJuego.duelosB)),
          const Center(child: Text('VS', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, letterSpacing: 1))),
        ]),
      );

  Widget _disco(Color c) => Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(shape: BoxShape.circle, color: c.withValues(alpha: 0.3), border: Border.all(color: c, width: 2)),
        child: Center(child: Container(width: 6, height: 6, decoration: BoxDecoration(shape: BoxShape.circle, color: c))),
      );
}

class _AnilloRetos extends StatelessWidget {
  const _AnilloRetos({required this.fraccion});
  final double fraccion;
  @override
  Widget build(BuildContext context) => SizedBox(
        width: 46,
        height: 46,
        child: Stack(alignment: Alignment.center, children: [
          CircularProgressIndicator(
            value: fraccion.clamp(0, 1),
            strokeWidth: 5,
            color: ColorJuego.retos,
            backgroundColor: ColorJuego.retos.withValues(alpha: 0.18),
          ),
          const Icon(Icons.headphones_rounded, color: ColorJuego.retos, size: 20),
        ]),
      );
}
