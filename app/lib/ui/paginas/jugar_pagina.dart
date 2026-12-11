import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/material.dart';

import '../../nucleo/aviso_errores.dart';
import '../../nucleo/bloqueo_youtube.dart';
import '../../nucleo/catalogo.dart';
import '../../nucleo/coleccion.dart' show Json;
import '../../nucleo/dedicatorias.dart';
import '../../nucleo/elegir_letra.dart';
import '../../nucleo/juegos_musicales.dart';
import '../../nucleo/streams.dart' show Fuente;
import '../../reproduccion/jugador.dart';
import '../../reproduccion/reproductor.dart';
import '../../reproduccion/sin_internet.dart' show esFalloDeRed;
import '../premium/dedicatoria_ui.dart' show controlDeReproductor;
import '../servicios.dart';
import '../tema.dart';
import 'adivina_pagina.dart';
import 'descubrir_pagina.dart';
import 'duelos_pagina.dart';
import 'retos_escucha_pagina.dart';

/// «Jugar»: la puerta a los tres juegos musicales de la Comunidad (Adivina la canción, Duelos de
/// canciones y Retos de escucha) y a «Descubrir», con lo que espera tu turno y tus insignias.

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
  static const descubrir = Color(0xFF38BDF8); // celeste: lo nuevo

  /// El fondo de color entero de una partida de Adivina (un ciruela hondo del rosa del juego).
  static const adivinaFondo = Color(0xFF2A0B1D);

  /// Las opciones y paneles sobre ese fondo.
  static const adivinaPanel = Color(0xFF3F1430);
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

/// Por qué no sonó un fragmento.
enum FalloFragmento {
  /// Sin internet o la red se cortó.
  sinRed,

  /// YouTube frenó la conexión o el video pide confirmar la edad (bloqueo_youtube.dart).
  bloqueo,

  /// Video borrado, privado o no disponible en el país.
  noDisponible,

  /// Buscar el enlace de sonido tardó demasiado.
  tiempo,

  /// El motor de sonido aparte no se pudo crear.
  motor,

  /// El motor no pudo abrir el enlace.
  abrir,

  /// Abrió, pero no empezó a sonar.
  noArranca,

  /// Otra cosa.
  otro,
}

/// Lo que se anota en el aviso de errores cuando un fragmento no suena (sin datos de la persona: solo el
/// motivo, el video del juego y el primer renglón del error).
class ErrorFragmento implements Exception {
  const ErrorFragmento(this.motivo, this.videoId, [this.detalle = '']);
  final FalloFragmento motivo;
  final String videoId, detalle;
  @override
  String toString() => 'Adivina: el fragmento no sonó (${motivo.name}) · $videoId${detalle.isEmpty ? '' : ' · $detalle'}';
}

/// El motivo de un error al buscar o abrir el sonido.
FalloFragmento motivoDeFallo(Object e) {
  if (e is TimeoutException) return FalloFragmento.tiempo;
  if (bloqueoDeYoutube(e) != null) return FalloFragmento.bloqueo;
  if (esFalloDeRed(e)) return FalloFragmento.sinRed;
  if (RegExp(r'unplayable|unavailable|not available|private|removed|deleted|terminated|copyright|ninguna pista|'
          r'no dio ninguna|no disponible|VideoUnavailable|VideoRequiresPurchase', caseSensitive: false)
      .hasMatch('$e')) {
    return FalloFragmento.noDisponible;
  }
  return FalloFragmento.otro;
}

/// El de verdad: un motor de sonido APARTE del reproductor de Caudal (como el tono del despertador).
///
/// Así el fragmento no pasa por el reproductor: no sale con su título ni su carátula en la notificación,
/// la pantalla de bloqueo ni los controles multimedia (eso regalaría la respuesta de «Adivina la
/// canción»), no entra al historial de escuchas, ni a «Escuchando ahora», ni a los logros, ni a los
/// retos de escucha. La música que sonaba se pausa al empezar y vuelve a sonar al salir ([parar]).
///
/// Nunca se queda colgado: cada paso (pausar la música, buscar el enlace, abrir, arrancar) tiene su
/// tiempo límite. Si el enlace falla, se prueba otra vez empezando por otro cliente de YouTube y, si el
/// video no se puede oír (borrado, con restricción de edad, bloqueado), otra subida de LA MISMA canción
/// (como hace el reproductor principal). Si aun así no suena, [ultimoFallo] dice por qué y se anota en
/// el aviso de errores.
class FragmentoAparte implements FragmentoJuego {
  FragmentoAparte({
    required this.resolver,
    required this.crearMotor,
    required this.musicaSonando,
    required this.pausarMusica,
    required this.reanudarMusica,
    this.resolverOtraVez,
    this.buscarOtra,
    this.alFallar,
    this.esperaMaxima = const Duration(seconds: 10),
    this.esperaPaso = const Duration(seconds: 3),
    this.esperaArranque = const Duration(seconds: 6),
  });

  /// El enlace de sonido de un video (solo audio).
  final Future<Fuente> Function(String videoId) resolver;

  /// Lo mismo, empezando por otro cliente de YouTube (segundo intento).
  final Future<Fuente> Function(String videoId)? resolverOtraVez;

  /// Otra subida de la misma canción (null si no hay).
  final Future<String?> Function(Json pista, String malo)? buscarOtra;

  /// Para anotar por qué no sonó (en la app: el aviso de errores).
  final void Function(ErrorFragmento e)? alFallar;

  final Jugador Function() crearMotor;
  final bool Function() musicaSonando;
  final Future<void> Function() pausarMusica;
  final Future<void> Function() reanudarMusica;

  /// Lo más que se espera el enlace de sonido.
  final Duration esperaMaxima;

  /// Lo más que se espera pausar la música o el motor y abrir el enlace.
  final Duration esperaPaso;

  /// Con el enlace abierto, lo más que se espera a que empiece a sonar.
  final Duration esperaArranque;

  Jugador? _motor;
  int _gen = 0;
  bool _pausamos = false;

  /// Por qué no sonó el último fragmento (null si sonó).
  FalloFragmento? ultimoFallo;

  /// Enlaces ya pedidos por adelantado (la siguiente canción se busca mientras se ve el resultado).
  final Map<String, Future<Fuente>> _listas = {};

  /// Videos que no se pueden oír → la otra subida que sí ('' = no hay otra).
  final Map<String, String> _alterno = {};

  /// Busca ya el sonido de [pista] para que, al tocarle, empiece al momento.
  void precargar(Json pista) {
    final vid = '${pista['video_id'] ?? ''}';
    if (vid.isEmpty || _listas.containsKey(vid)) return;
    if (_listas.length > 4) _listas.remove(_listas.keys.first);
    final f = resolver(_alterno[vid]?.isNotEmpty == true ? _alterno[vid]! : vid).timeout(esperaMaxima);
    f.catchError((Object _) {
      _listas.remove(vid);
      return Future<Fuente>.error('');
    }).ignore();
    _listas[vid] = f;
  }

  /// El de la app. Null en la web: allí el único que suena canciones de YouTube es el reproductor
  /// principal, que enseñaría la canción.
  static FragmentoJuego? de(BuildContext context) {
    if (kIsWeb) return null;
    try {
      final s = Caudal.leer(context);
      final r = s.reproductor;
      return FragmentoAparte(
        resolver: (vid) => s.streams.resolver(vid, video: false),
        resolverOtraVez: (vid) {
          s.streams.olvidar(vid);
          return s.streams.resolver(vid, video: false, intento: 1);
        },
        buscarOtra: (pista, malo) => ElegirLetra.buscarOtraSubida(pista, malo,
            (texto, filtro) => Catalogo.buscar(texto, filtro: filtro, limite: 8).timeout(const Duration(seconds: 8))),
        alFallar: (e) => AvisoErrores.capturar(e, StackTrace.fromString('adivina_fragmento:${e.motivo.name}'),
            origen: 'adivina_fragmento'),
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

  /// Corta el fragmento en curso (p. ej. porque la canción se cambia por otra) sin devolver la música.
  void cancelar() {
    _gen++;
    final m = _motor;
    if (m != null) unawaited(m.pause().timeout(esperaPaso).catchError((_) {}));
  }

  /// Busca el enlace: el pedido por adelantado, si lo hay; si falla, otra vez con otro cliente; si el
  /// video no se puede oír, otra subida de la misma canción.
  Future<Fuente> _fuente(Json pista, String vid, int gen) async {
    final conocido = _alterno[vid];
    final usar = conocido != null && conocido.isNotEmpty ? conocido : vid;
    Object? fallo;
    try {
      return await (_listas.remove(vid) ?? resolver(usar)).timeout(esperaMaxima);
    } catch (e) {
      fallo = e;
    }
    if (gen != _gen) throw fallo;
    var motivo = motivoDeFallo(fallo);
    if (motivo == FalloFragmento.sinRed) throw fallo;
    // otro intento empezando por otro cliente (YouTube falla a ratos sin motivo)
    final otraVez = resolverOtraVez;
    if (otraVez != null && motivo != FalloFragmento.noDisponible) {
      try {
        return await otraVez(usar).timeout(esperaMaxima);
      } catch (e) {
        fallo = e;
        motivo = motivoDeFallo(e);
      }
      if (gen != _gen) throw fallo;
    }
    // no se puede oír ese video: otra subida de la misma canción
    final buscar = buscarOtra;
    if (buscar != null && conocido == null &&
        (motivo == FalloFragmento.noDisponible || motivo == FalloFragmento.bloqueo || motivo == FalloFragmento.otro)) {
      String? otro;
      try {
        otro = await buscar(pista, vid).timeout(esperaMaxima);
      } catch (_) {}
      _alterno[vid] = otro ?? '';
      if (gen != _gen) throw fallo;
      if (otro != null && otro.isNotEmpty) {
        return resolver(otro).timeout(esperaMaxima);
      }
    }
    throw fallo;
  }

  bool _fallo(FalloFragmento m, String vid, [Object? e]) {
    ultimoFallo = m;
    final detalle = e == null ? '' : '${e.runtimeType}: ${'$e'.split('\n').first}';
    try {
      alFallar?.call(ErrorFragmento(m, vid, detalle.length > 200 ? detalle.substring(0, 200) : detalle));
    } catch (_) {}
    return false;
  }

  @override
  Future<bool> sonar(Json pista, int inicio, Duration largo, {VoidCallback? alEmpezar}) async {
    final gen = ++_gen;
    ultimoFallo = null;
    final vid = '${pista['video_id'] ?? ''}';
    if (vid.isEmpty) return _fallo(FalloFragmento.otro, '', 'sin video');
    // lo que sonaba se calla (una sola vez: vuelve al salir del juego); si no contesta, se sigue igual
    if (!_pausamos && musicaSonando()) {
      _pausamos = true;
      try {
        await pausarMusica().timeout(esperaPaso);
      } catch (_) {}
    }
    final Jugador m;
    try {
      m = _motor ??= crearMotor();
    } catch (e) {
      return _fallo(FalloFragmento.motor, vid, e);
    }
    try {
      await m.pause().timeout(esperaPaso);
    } catch (_) {}
    if (gen != _gen) return false;
    final Fuente fuente;
    try {
      fuente = await _fuente(pista, vid, gen);
    } catch (e) {
      if (gen != _gen) return false;
      return _fallo(motivoDeFallo(e), vid, e);
    }
    if (gen != _gen) return false;
    try {
      await m.open(fuente, inicio: Duration(seconds: inicio < 0 ? 0 : inicio), play: true).timeout(esperaPaso * 2);
    } catch (e) {
      if (gen != _gen) return false;
      return _fallo(e is TimeoutException ? FalloFragmento.abrir : motivoDeFallo(e) == FalloFragmento.otro
          ? FalloFragmento.abrir : motivoDeFallo(e), vid, e);
    }
    // ¿Ya se OYE? mpv y ExoPlayer dicen «sonando» en cuanto se pide, aunque aún estén cargando el trozo:
    // antes el fragmento se contaba desde ahí y, con poca señal, se iba casi entero en silencio. Ahora
    // cuenta solo cuando la posición avanza (o lleva 1,5 s sonando sin cargar, por si el motor no la da).
    String? errorMotor;
    StreamSubscription<String>? oyente;
    try {
      oyente = m.stream.error.listen((e) => errorMotor ??= e);
    } catch (_) {}
    try {
      const paso = Duration(milliseconds: 100);
      final reloj = Stopwatch()..start();
      Duration? p0;
      var quieto = Duration.zero;
      while (true) {
        if (gen != _gen) return false;
        if (errorMotor != null) return _fallo(FalloFragmento.abrir, vid, errorMotor);
        if (reloj.elapsed >= esperaArranque) return _fallo(FalloFragmento.noArranca, vid);
        final st = m.state;
        if (st.playing && !st.buffering) {
          p0 ??= st.position;
          quieto += paso;
          if (st.position - p0 >= const Duration(milliseconds: 200) || quieto >= const Duration(milliseconds: 1500)) break;
        } else {
          p0 = null;
          quieto = Duration.zero;
        }
        await Future<void>.delayed(paso);
      }
      if (gen != _gen) return false;
      alEmpezar?.call();
      // suena [largo] de canción de verdad (si se atasca, como mucho [largo] + 3 s de reloj)
      final desde = m.state.position;
      final tope = Stopwatch()..start();
      while (m.state.position - desde < largo && tope.elapsed < largo + const Duration(seconds: 3)) {
        await Future<void>.delayed(paso);
        if (gen != _gen) return true;
        if (m.state.position < desde) break; // volvió atrás: algo raro, se corta
      }
      if (gen == _gen) {
        try {
          await m.pause().timeout(esperaPaso);
        } catch (_) {}
      }
      return true;
    } finally {
      unawaited(oyente?.cancel());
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
          await m.stop().timeout(esperaPaso);
          await m.dispose().timeout(esperaPaso);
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
  const JugarPagina({super.key, this.api, this.fragmento, this.abrirDescubrir});

  /// Para las pruebas (en la app se usa la sesión de la cuenta).
  final JuegosApi? api;
  final FragmentoJuego? fragmento;

  /// Para las pruebas: qué hace la tarjeta «Descubrir» (en la app abre DescubrirPagina).
  final void Function(BuildContext context)? abrirDescubrir;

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
                const Text('Adivina canciones, decide los duelos de la semana, cumple tus retos y descubre música nueva.', style: estiloSecundario),
                const SizedBox(height: Esp.xl),
                _TarjetaJuego(
                  titulo: 'Adivina la canción',
                  detalle: _pend.total > 0
                      ? (_pend.total == 1 ? '1 partida espera tu turno' : '${_pend.total} partidas esperan tu turno')
                      : 'Fácil, normal o difícil: ¿cuál suena?',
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
                const SizedBox(height: Esp.m),
                _TarjetaJuego(
                  titulo: 'Descubrir',
                  detalle: 'Canciones nuevas para ti en 15 s. Desliza para quedártelas.',
                  color: ColorJuego.descubrir,
                  dibujo: const _Mazo(),
                  alTocar: () => (widget.abrirDescubrir ?? DescubrirPagina.abrir)(context),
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

/// Dos tarjetas una sobre otra, la de arriba un poco girada (el mazo de «Descubrir»).
class _Mazo extends StatelessWidget {
  const _Mazo();

  Widget _carta(Color c, double giro, {Widget? hijo}) => Transform.rotate(
        angle: giro,
        child: Container(
          width: 34,
          height: 44,
          decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(8)),
          alignment: Alignment.center,
          child: hijo,
        ),
      );

  @override
  Widget build(BuildContext context) => Stack(alignment: Alignment.center, children: [
        _carta(ColorJuego.descubrir.withValues(alpha: 0.35), -0.22),
        _carta(ColorJuego.descubrir, 0.12, hijo: const Icon(Icons.favorite_rounded, size: 18, color: Color(0xFF06283A))),
      ]);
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
