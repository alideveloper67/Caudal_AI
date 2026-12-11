// Modo karaoke (donadores): la letra a pantalla completa al estilo de las letras de Apple Music.
//  - fondo con los colores de la carátula, vivo y fluido (ver [FondoFluido]);
//  - versos grandes en negrita, alineados a la izquierda: el que suena en blanco pleno y llenándose
//    palabra a palabra (o a lo largo del verso si la letra no trae el tiempo de cada palabra); los
//    demás atenuados y algo desenfocados;
//  - se desplaza sola y suave para dejar el verso que suena en el tercio de arriba;
//  - tocar un verso lleva la canción a ese momento;
//  - «•••» en las pausas instrumentales largas;
//  - controles mínimos abajo (avance, play/pausa) que se esconden solos y vuelven al tocar.
//
// Fluidez: la posición se interpola con un Ticker (el reproductor avisa 5 veces por segundo) y solo
// se avisa a la lista cuando cambia el verso; el barrido del verso que suena se repinta en su propia
// capa ([LineaKaraoke]) sin reconstruir nada. En pausa, con «quitar animaciones» o con el ahorro de
// batería no queda nada moviéndose y se apagan el desenfoque y el fondo vivo.
//
// Reutiliza la letra del reproductor (su caché, el desfase de «Sincronía», la traducción, la
// pronunciación y el diseño de letra elegido). «Bajar la voz» solo aparece si el motor puede.
//
// Además, como el karaoke del escritorio (karaoke_escenario.dart y karaoke_mandos.dart):
//  - «Escenario»: el verso enorme palabra por palabra con la bola, luces, 3-2-1 tras las pausas largas;
//    «Letra entera» es la vista de siempre (se recuerda la elegida);
//  - «Voz y tono»: Original / Voz baja / Sin voz y el tono de −6 a +6 (solo Android con el motor normal);
//  - «Micrófono»: puntaje si cantas cuando toca; se pide el permiso al tocarlo, solo se mira el volumen
//    en memoria (no se graba ni se guarda) y al terminar la canción sale el resultado para compartir;
//  - gira en horizontal mientras está abierto;
//  - sin los beneficios de donador se puede mirar un rato (vista previa) y los mandos llevan candado.

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart' show openAppSettings;

import '../../nucleo/ahorro.dart';
import '../../nucleo/coleccion.dart' show Json;
import '../../nucleo/karaoke_audio.dart';
import '../../nucleo/karaoke_microfono.dart';
import '../../nucleo/palabras_letra.dart' show absolutas, palabrasDeLetra;
import '../../nucleo/premium_letras.dart';
import '../../nucleo/ritmo.dart';
import '../../nucleo/ritmo_fondo.dart';
import '../../nucleo/traductor.dart';
import '../../reproduccion/reproductor.dart';
import '../comunes.dart' show Portada;
import '../premium/candado_donador.dart';
import '../reproductor/karaoke_escenario.dart';
import '../reproductor/karaoke_mandos.dart';
import '../reproductor/karaoke_piezas.dart';
import '../reproductor/letra_aspecto.dart';
import '../reproductor/letra_idiomas.dart';
import '../reproductor/linea_karaoke.dart';
import '../reproductor/mascota_vida.dart';
import '../reproductor/paleta_portada.dart';
import '../premium/letra_escena.dart';
import '../servicios.dart';
import 'reproductor_pagina.dart' show BotonDisenoLetra, BotonSincronia, BotonTraducir, avisoDesfaseLetra, desfaseDeLetra, letraCambiada, letraDeCancion, lineasDeLetra, momentoDeVerso;

class KaraokePagina extends StatefulWidget {
  const KaraokePagina({super.key, required this.pista, this.letra});

  final Json pista;

  /// La letra ya cargada (si no, se busca).
  final Map<String, dynamic>? letra;

  /// Tras cuánto sin tocar la pantalla se esconden los controles (mientras suena).
  static const esconderTras = Duration(seconds: 4);

  /// Lo que dura la vista previa para quien todavía no es donador.
  static const vistaPrevia = Duration(seconds: 45);

  /// Cada cuánto se mira el micrófono mientras da puntaje.
  static const oirCada = Duration(milliseconds: 50);

  /// Se abre con un fundido suave (sin él con «quitar animaciones»).
  static Future<void> abrir(BuildContext context, Json pista, {Map<String, dynamic>? letra}) {
    final quieto = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return Navigator.of(context).push(PageRouteBuilder<void>(
      transitionDuration: quieto ? Duration.zero : const Duration(milliseconds: 320),
      reverseTransitionDuration: quieto ? Duration.zero : const Duration(milliseconds: 220),
      pageBuilder: (_, _, _) => KaraokePagina(pista: pista, letra: letra),
      transitionsBuilder: (_, a, _, hijo) => FadeTransition(opacity: a, child: hijo),
    ));
  }

  @override
  State<KaraokePagina> createState() => _KaraokePaginaState();
}

class _KaraokePaginaState extends State<KaraokePagina> with SingleTickerProviderStateMixin {
  late Json _pista = widget.pista;
  Map<String, dynamic>? _letra;
  List<(int, String)> _ls = const [];
  List<ItemKaraoke> _items = const [];
  List<GlobalKey> _llaves = const [];
  Reproductor? _r;
  Servicios? _s;
  final _scroll = ScrollController();
  PaletaPortada _paleta = PaletaPortada.neutra;
  String _urlPaleta = '';
  bool _quieto = false;

  /// La fila que suena (solo la escucha la lista: cambia unas pocas veces por verso).
  final _actual = ValueNotifier<int>(-1);

  /// Los ms de la letra que suenan ahora (posición interpolada + adelanto): los usan los «•••».
  final _ms = ValueNotifier<int>(0);

  /// El reloj que interpola entre los avisos de posición (solo corre mientras suena).
  late final Ticker _reloj = createTicker(_tic);
  int _basePos = 0;
  Duration _baseTic = Duration.zero, _ultimoTic = Duration.zero;

  /// ¿Se ven los controles de abajo? Se esconden solos mientras suena.
  final _controles = ValueNotifier<bool>(true);
  Timer? _esconder;

  /// La persona está recorriendo la letra con el dedo: sin desenfoque ni desplazamiento automático.
  final _explorando = ValueNotifier<bool>(false);
  Timer? _finExplorar;

  /// Lo que va bajo el verso (traducción y pronunciación) y el tiempo de cada palabra, si la letra lo trae.
  List<String> _trad = const [];
  List<String> _pron = const [];
  String _pedidaTrad = '', _pedidaPron = '';
  List<List<(int, int)>?>? _pal;

  String get _clave => '${_pista['clave']}';

  /// Lo que se adelanta la letra: los 250 ms de siempre más lo que movió la persona con «Sincronía».
  int get _adelanto => 250 + desfaseDeLetra(_clave);

  // ------------------------------------------------------------ escenario, voz, tono y micrófono

  /// «Escenario» o «Letra entera» (se recuerda; la primera vez, la letra entera como hasta ahora).
  bool _escenario = false;

  /// Sin beneficios de donador: se mira un rato y los mandos llevan candado.
  late final bool _previa = !esPremiumLetras();
  final _previaTerminada = ValueNotifier<bool>(false);
  Timer? _finPrevia;

  String _voz = 'original';
  int _tono = 0;

  /// La velocidad de la canción al entrar (con el tono cambiado, la del motor es la del tono).
  double _velAntes = 1;
  bool _sonidoTocado = false;
  Timer? _aplicarTras;

  MicrofonoKaraoke? _micro;
  final _puntaje = PuntajeKaraoke();
  Timer? _oido;
  int _ticOido = 0;
  final _ticMicro = ValueNotifier<int>(0);
  final _avisos = ValueNotifier<List<AvisoPuntaje>>(const []);
  final _resultado = ValueNotifier<ResultadoKaraoke?>(null);
  String _puntuada = '';

  /// Lo que ocupan los controles de abajo (el verso del escenario se centra en lo que queda).
  final _llavePanel = GlobalKey();
  final _altoPanel = ValueNotifier<double>(220);

  bool get _microEncendido => _micro?.encendido ?? false;

  @override
  void initState() {
    super.initState();
    _poner(widget.letra);
    if (widget.letra == null) _cargarLetra(_pista);
    // mientras está abierto se puede girar el teléfono (la app es vertical)
    unawaited(SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]).catchError((_) {}));
    if (_previa) {
      _finPrevia = Timer(KaraokePagina.vistaPrevia, () {
        if (!mounted) return;
        _previaTerminada.value = true;
        unawaited(_apagarMicro());
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _quieto = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (_r == null) {
      _s = Caudal.leer(context);
      _r = _s!.reproductor
        ..addListener(_alCambiarCancion)
        ..posicion.addListener(_alAvanzar);
      avisoDesfaseLetra.addListener(_alCorregir);
      _s!.ajustes.addListener(_alCambiarAjustes);
      Ahorro.i.addListener(_alCambiarAhorro);
      final a = _s!.ajustes;
      _escenario = a.tiene('karaoke_vista') && a.texto('karaoke_vista') == 'escenario';
      _voz = _previa ? 'original' : vozValida(a.tiene('karaoke_voz') ? a.texto('karaoke_voz') : null);
      _velAntes = _r!.velocidad <= 0 ? 1.0 : _r!.velocidad;
      if (_voz != 'original') _aplicarSonido();
      _idiomas();
      _alAvanzar();
      _programarEsconder();
    }
    _sincronizarReloj();
  }

  @override
  void dispose() {
    final r = _r;
    r?.removeListener(_alCambiarCancion);
    r?.posicion.removeListener(_alAvanzar);
    avisoDesfaseLetra.removeListener(_alCorregir);
    _s?.ajustes.removeListener(_alCambiarAjustes);
    Ahorro.i.removeListener(_alCambiarAhorro);
    _esconder?.cancel();
    _finExplorar?.cancel();
    _reloj.dispose();
    // la voz vuelve sola al salir: nadie quiere sorpresas en la siguiente canción
    if (r != null) {
      try {
        if (r.bajarVoz) unawaited(r.ponerBajarVoz(false).catchError((_) {}));
      } catch (_) {}
      // y el tono y la voz del escenario, como estaban
      if (_sonidoTocado) {
        try {
          unawaited(r.fijarKaraoke(tasa: _velAntes).catchError((_) {}));
        } catch (_) {}
      }
    }
    _aplicarTras?.cancel();
    _finPrevia?.cancel();
    _oido?.cancel();
    _micro?.dispose(); // suelta el micrófono
    _ticMicro.dispose();
    _avisos.dispose();
    _resultado.dispose();
    _previaTerminada.dispose();
    _altoPanel.dispose();
    unawaited(SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]).catchError((_) {}));
    _scroll.dispose();
    _actual.dispose();
    _ms.dispose();
    _controles.dispose();
    _explorando.dispose();
    super.dispose();
  }

  bool get _sonando => _r?.estado == EstadoRepro.sonando;

  void _poner(Map<String, dynamic>? l) {
    _letra = l;
    _ls = l == null ? const [] : lineasDeLetra(l);
    _pal = palabrasDeLetra(l);
    _items = itemsKaraoke(_ls, palabras: _pal);
    _llaves = List.generate(_items.length, (_) => GlobalKey());
    _actual.value = -1;
    _trad = const [];
    _pron = const [];
    _pedidaTrad = '';
    _pedidaPron = '';
    if (_s != null) {
      _idiomas();
      _alAvanzar();
      _sincronizarReloj();
      _programarEsconder();
    }
  }

  /// Pide la traducción y la pronunciación según las capas elegidas (como en la letra del reproductor).
  void _idiomas() {
    final a = _s?.ajustes;
    if (a == null || !mounted) return;
    final textos = [for (final l in _ls) l.$2];
    final clave = '$_clave|${_ls.length}|${'${_letra?['texto'] ?? ''}'.length}';
    final destino = destinoTraduccion(a);
    if (textos.isNotEmpty && a.sino(ajTraduccion) && _pedidaTrad != '$clave|$destino') {
      final pedida = _pedidaTrad = '$clave|$destino';
      Traductor.traducir(clave, textos, destino: destino).then((t) {
        if (mounted && _pedidaTrad == pedida) setState(() => _trad = t == null || t.mismoIdioma ? const [] : t.lineas);
      });
    }
    if (textos.isNotEmpty && a.sino(ajPronunciacion) && _pedidaPron != clave) {
      _pedidaPron = clave;
      Traductor.pronunciar(clave, textos).then((p) {
        if (mounted && _pedidaPron == clave) setState(() => _pron = p);
      });
    }
    if (!a.sino(ajTraduccion)) _pedidaTrad = '';
    if (!a.sino(ajPronunciacion)) _pedidaPron = '';
  }

  /// Cambió una capa o el modo aprender: se pide lo que falte y se repinta.
  void _alCambiarAjustes() {
    if (!mounted) return;
    _idiomas();
    setState(() {});
  }

  void _alCambiarAhorro() {
    if (mounted) setState(() {});
  }

  void _cargarLetra(Json p) {
    final clave = '${p['clave']}';
    letraDeCancion(p).then((l) {
      if (mounted && _clave == clave) setState(() => _poner(l));
    }).catchError((_) {
      if (mounted && _clave == clave) setState(() => _poner(const {'texto': '', 'lineas': []}));
    });
  }

  void _alCambiarCancion() {
    final nueva = _r?.actual;
    if (nueva == null) {
      if (mounted && Navigator.of(context).canPop()) Navigator.of(context).maybePop();
      return;
    }
    if (!mounted) return;
    if ('${nueva['clave']}' != _clave) _terminarPuntaje(); // canción nueva: cómo te fue en la que acaba
    if ('${nueva['clave']}' == _clave) {
      // pausa o play: el reloj, los controles y lo que depende del estado
      _sincronizarReloj();
      if (_sonando) {
        _programarEsconder();
      } else {
        _mostrarControles(programar: false);
      }
      setState(() {});
      return;
    }
    setState(() {
      _pista = nueva;
      _poner(null);
    });
    _cargarLetra(nueva);
  }

  void _alCorregir() {
    final l = letraCambiada(_clave, _letra);
    if (l != null && _letra != null && mounted) setState(() => _poner(l));
    _alAvanzar();
    if (mounted) setState(() {});
  }

  // ------------------------------------------------------------ la posición

  /// El reloj corre solo si suena, hay versos y no se pidió quietud (con «quitar animaciones» la
  /// letra avanza con los avisos del reproductor, sin pedir un cuadro a cada refresco).
  void _sincronizarReloj() {
    final debe = mounted && _sonando && _items.isNotEmpty && !_quieto;
    if (debe && !_reloj.isActive) {
      _baseTic = _ultimoTic = Duration.zero;
      _basePos = _r?.posicion.value.inMilliseconds ?? 0;
      _reloj.start();
    } else if (!debe && _reloj.isActive) {
      _reloj.stop();
      _alAvanzar();
    }
  }

  void _tic(Duration t) {
    _ultimoTic = t;
    final r = _r;
    if (r == null) return;
    // con el tono cambiado el motor va a la velocidad del tono, pero la canción sigue a la de antes
    final vel = _tono != 0 && _sonidoTocado ? _velAntes : (r.velocidad <= 0 ? 1.0 : r.velocidad);
    // entre aviso y aviso se avanza al ritmo de la canción; si el reproductor se atasca, no se adelanta más de 1 s
    final extra = ((t - _baseTic).inMicroseconds / 1000 * vel).clamp(0.0, 1000.0).round();
    _ponerMs(_basePos + extra + _adelanto);
  }

  void _alAvanzar() {
    final r = _r;
    if (r == null || !mounted) return;
    final pos = r.posicion.value.inMilliseconds;
    // la canción llega a su final con el micrófono puesto: sale el resultado
    final total = r.duracion.value.inMilliseconds;
    if (_microEncendido && total > 5000 && pos >= total - 900 && _puntuada != _clave) _terminarPuntaje();
    if (_reloj.isActive) {
      _basePos = pos;
      _baseTic = _ultimoTic;
      // un aviso que llega un poco por detrás no hace retroceder la letra (sí un salto de verdad)
      final ms = pos + _adelanto;
      if (ms < _ms.value && _ms.value - ms < 250) return;
      _ponerMs(ms);
    } else {
      // sin interpolar: el medio paso de los avisos que falta
      _ponerMs(pos + _adelanto + 100);
    }
  }

  void _ponerMs(int ms) {
    _ms.value = ms;
    final i = indiceKaraoke(_items, ms, desde: _actual.value);
    if (i == _actual.value) return;
    _actual.value = i;
    _centrar(i);
  }

  /// Lleva el verso [i] al tercio de arriba, suave (al terminar el cuadro, con la lista ya al día).
  void _centrar(int i, {bool forzar = false}) {
    if (i < 0 || (_explorando.value && !forzar)) return;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || i >= _llaves.length) return;
      final dura = _quieto ? Duration.zero : const Duration(milliseconds: 650);
      final objeto = _llaves[i].currentContext?.findRenderObject();
      final pos = _scroll.position;
      if (objeto != null && objeto.attached) {
        pos.ensureVisible(objeto, alignment: 0.28, duration: dura, curve: Curves.easeOutCubic);
      } else {
        // aún no construido (un salto lejos): a ojo, y al llegar se afina
        final destino = (i * 96.0).clamp(pos.minScrollExtent, pos.maxScrollExtent);
        if (dura == Duration.zero) {
          pos.jumpTo(destino);
        } else {
          pos.animateTo(destino, duration: dura, curve: Curves.easeOutCubic);
        }
      }
    });
  }

  bool _alDesplazar(UserScrollNotification n) {
    if (n.direction == ScrollDirection.idle) {
      // soltó: un momento para leer y la letra vuelve sola al verso que suena
      _finExplorar?.cancel();
      _finExplorar = Timer(const Duration(milliseconds: 2500), () {
        if (!mounted) return;
        _explorando.value = false;
        _centrar(_actual.value);
      });
    } else {
      _finExplorar?.cancel();
      _explorando.value = true;
    }
    return false;
  }

  void _saltarA(ItemKaraoke it) {
    final r = _r;
    if (r == null) return;
    _finExplorar?.cancel();
    _explorando.value = false;
    unawaited(r.buscar(momentoDeVerso(it.inicio, _clave)).catchError((_) {}));
  }

  // ------------------------------------------------------------ escenario, voz y tono

  void _ponerVista(bool escenario) {
    setState(() => _escenario = escenario);
    unawaited(_s?.ajustes.poner('karaoke_vista', escenario ? 'escenario' : 'lista').catchError((_) {}));
    if (!escenario) _centrar(_actual.value, forzar: true);
  }

  /// ¿Puede el motor de ahora cambiar la voz y el tono?
  bool get _puedeSonido {
    try {
      return _r?.puedeSonidoKaraoke ?? false;
    } catch (_) {
      return false; // un reproductor de pruebas sin esto
    }
  }

  /// Por qué no se puede, dicho sin jerga.
  String get _motivoSinSonido {
    if (kIsWeb) return 'En la versión web no se puede cambiar la voz ni el tono: el sonido lo pone el navegador.';
    if (defaultTargetPlatform == TargetPlatform.iOS) return 'En iPhone todavía no se puede cambiar la voz ni el tono.';
    try {
      if (_r?.vozKaraokeFallo ?? false) {
        return 'Este teléfono no aceptó el cambio de voz y tono, así que la canción suena normal.';
      }
    } catch (_) {}
    return 'Ahora la música suena con el reproductor de respaldo, que no permite cambiar la voz ni el tono. '
        'Vuelve a intentarlo con otra canción.';
  }

  void _abrirVozYTono() {
    if (_previa) return _candado();
    HojaVozYTono.abrir(context, voz: _voz, tono: _tono, puede: _puedeSonido, motivo: _motivoSinSonido,
        alCambiar: (v, t) {
      if (!mounted) return;
      setState(() {
        _voz = v;
        _tono = t;
      });
      unawaited(_s?.ajustes.poner('karaoke_voz', v).catchError((_) {}));
      // varios toques seguidos, un solo cambio de filtros (rehacerlos corta el sonido un instante)
      _aplicarTras?.cancel();
      _aplicarTras = Timer(const Duration(milliseconds: 260), _aplicarSonido);
    });
  }

  void _aplicarSonido() {
    final r = _r;
    if (r == null || !mounted || !_puedeSonido) return;
    final (tasa, af, sinCorreccion) = sonidoKaraokeTelefono(_voz, _tono, tempo: _velAntes);
    _sonidoTocado = true;
    _basePos = r.posicion.value.inMilliseconds;
    _baseTic = _ultimoTic;
    unawaited(r.fijarKaraoke(af: af, tasa: tasa, sinCorreccionTono: sinCorreccion).catchError((_) {}));
  }

  // ------------------------------------------------------------ micrófono y puntaje

  void _candado() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => const SafeArea(
        child: CandadoDonador(
          icono: Icons.mic_external_on_rounded,
          titulo: 'El karaoke es para donadores',
          texto: 'Con los beneficios de donador cantas en el escenario sin límite, bajas o quitas la voz, '
              'cambias el tono y ganas puntos con el micrófono.',
        ),
      ),
    );
  }

  Future<void> _alternarMicro() async {
    if (_previa) return _candado();
    if (_microEncendido) {
      _terminarPuntaje();
      await _apagarMicro();
      return;
    }
    final s = _s;
    if (s == null) return;
    if (!s.ajustes.tiene('karaoke_micro_explicado')) {
      if (!await preguntarMicrofono(context) || !mounted) return;
      unawaited(s.ajustes.poner('karaoke_micro_explicado', true).catchError((_) {}));
    }
    final m = _micro ??= MicrofonoKaraoke();
    final p = await m.encender();
    if (!mounted) return;
    if (p != PermisoMicro.concedido || !m.encendido) {
      final mensajero = s.mensajero.currentState;
      mensajero?.showSnackBar(SnackBar(
        content: Text(m.error),
        action: p == PermisoMicro.bloqueado ? SnackBarAction(label: 'Abrir ajustes', onPressed: () => openAppSettings()) : null,
      ));
      setState(() {});
      return;
    }
    _puntaje.empezar();
    _avisos.value = const [];
    _resultado.value = null;
    _puntuada = '';
    _ticOido = 0;
    _oido?.cancel();
    _oido = Timer.periodic(KaraokePagina.oirCada, _oir);
    setState(() {});
  }

  Future<void> _apagarMicro() async {
    _oido?.cancel();
    _oido = null;
    await _micro?.apagar();
    if (mounted) setState(() {});
  }

  /// Un instante del micrófono: si ahora toca cantar y si se oye tu voz.
  void _oir(Timer reloj) {
    final m = _micro;
    if (m == null || !m.encendido || !mounted) return;
    // el tiempo por las vueltas del reloj (si el teléfono se atrasa, se saltan vueltas y se cuentan igual)
    final dt = math.min(0.2, (reloj.tick - _ticOido) * KaraokePagina.oirCada.inMicroseconds / 1e6);
    _ticOido = reloj.tick;
    if (!_sonando || dt <= 0) return;
    final k = _actual.value;
    final ms = _ms.value;
    Object? verso;
    var toca = false;
    if (k >= 0 && k < _items.length && !_items[k].pausa) {
      final it = _items[k];
      verso = k;
      final p = (ms - it.inicio) / math.max(1, it.fin - it.inicio);
      toca = p > 0 && p < 1;
    }
    final r = _puntaje.oir(m.nivelAhora, verso, toca, dt);
    if (r != null && r.$1.isNotEmpty) {
      final l = _avisos.value;
      _avisos.value = [...l.skip(math.max(0, l.length - 2)), AvisoPuntaje(r.$1, r.$2, ms)];
    }
    _ticMicro.value++;
  }

  /// Acaba la canción (o se apaga el micrófono): con cuatro versos o más, el resultado.
  void _terminarPuntaje() {
    if (!_microEncendido) return;
    _puntaje.terminar();
    _puntuada = _clave;
    if (_puntaje.hayResultado) {
      _resultado.value = ResultadoKaraoke.de(_puntaje,
          titulo: '${_pista['titulo'] ?? ''}', artista: '${_pista['artista'] ?? ''}');
    }
    _puntaje.empezar();
    _avisos.value = const [];
  }

  /// Lo que ocupan los controles de abajo, medido tras pintar (cambia al girar o al esconderlos).
  void _medirPanel() {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ro = _llavePanel.currentContext?.findRenderObject();
      if (ro is RenderBox && ro.hasSize && (ro.size.height - _altoPanel.value).abs() > 1) {
        _altoPanel.value = ro.size.height;
      }
    });
  }

  // ------------------------------------------------------------ los controles

  void _mostrarControles({bool programar = true}) {
    _controles.value = true;
    if (programar) {
      _programarEsconder();
    } else {
      _esconder?.cancel();
    }
  }

  void _programarEsconder() {
    _esconder?.cancel();
    if (!mounted || !_sonando || _items.isEmpty) return;
    // con lector de pantalla nunca se esconden
    if (MediaQuery.maybeAccessibleNavigationOf(context) ?? false) return;
    _esconder = Timer(KaraokePagina.esconderTras, () {
      if (mounted && _sonando) _controles.value = false;
    });
  }

  AnalisisRitmo? _ritmo() {
    final s = _s;
    final clave = '${_pista['clave'] ?? ''}';
    if (s == null || clave.isEmpty) return null;
    try {
      return RitmoFondo.para(s.coleccion).de(clave);
    } catch (_) {
      return null;
    }
  }

  void _paletaDe(String url) {
    if (url == _urlPaleta) return;
    _urlPaleta = url;
    final hecha = paletaEnCache(url);
    if (hecha != null) {
      _paleta = hecha;
      return;
    }
    paletaDe(url).then((p) {
      if (mounted && _urlPaleta == url) setState(() => _paleta = p);
    });
  }

  @override
  Widget build(BuildContext context) {
    final r = _r!;
    final url = '${_pista['miniatura'] ?? ''}';
    _paletaDe(url);
    final sonando = _sonando;
    final ahorro = Ahorro.i.activo;
    final pal = _paleta;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Listener(
        // cualquier toque trae los controles de vuelta
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _mostrarControles(programar: sonando),
        child: Stack(children: [
          // el fondo: solo él sigue el cambio de color (la lista no se reconstruye con la transición)
          Positioned.fill(
            child: TweenAnimationBuilder<PaletaPortada>(
              tween: PaletaTween(end: pal),
              duration: _quieto ? Duration.zero : const Duration(milliseconds: 900),
              builder: (_, p, _) => FondoFluido(
                colores: [p.fondo, p.acento, p.contraste],
                enMovimiento: sonando && !_quieto && !ahorro,
              ),
            ),
          ),
          SafeArea(
            child: Column(children: [
              _cabecera(context, url),
              Expanded(
                child: Stack(children: [
                  Positioned.fill(child: _cuerpo(context, r, pal, ahorro)),
                  Positioned(left: 0, right: 0, bottom: 0, child: _panel(context, r, pal, sonando)),
                  // los puntos y cuánto se oye el micrófono, arriba a la izquierda (lejos de la letra)
                  if (_microEncendido)
                    Positioned(
                      left: 14,
                      top: 4,
                      child: IgnorePointer(
                        child: MedidorMicrofono(
                          tic: _ticMicro,
                          puntos: () => _puntaje.puntos,
                          racha: () => _puntaje.combo,
                          nivel: () => _micro?.nivelAhora ?? 0,
                          cantando: () => _puntaje.cantando,
                          acento: pal.acento,
                        ),
                      ),
                    ),
                  // al terminar la canción con el micrófono: estrellas, puntos y nivel para compartir
                  Positioned.fill(
                    child: ValueListenableBuilder<ResultadoKaraoke?>(
                      valueListenable: _resultado,
                      builder: (_, res, _) => res == null
                          ? const SizedBox.shrink()
                          : ColoredBox(
                              color: const Color(0xB3000000),
                              child: ResultadoKaraokeVista(
                                r: res,
                                acento: pal.acento,
                                acento2: _acento2(pal),
                                alCerrar: () => _resultado.value = null,
                              ),
                            ),
                    ),
                  ),
                  // la vista previa se acabó (sin beneficios de donador)
                  if (_previa)
                    Positioned.fill(
                      child: ValueListenableBuilder<bool>(
                        valueListenable: _previaTerminada,
                        builder: (_, fin, _) => !fin
                            ? const SizedBox.shrink()
                            : const ColoredBox(
                                color: Color(0xCC000000),
                                child: CandadoDonador(
                                  icono: Icons.mic_external_on_rounded,
                                  titulo: 'Hasta aquí la vista previa',
                                  texto: 'El karaoke es para donadores: el escenario sin límite, bajar o quitar la voz, '
                                      'cambiar el tono y ganar puntos con el micrófono.',
                                ),
                              ),
                      ),
                    ),
                ]),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  /// El segundo color del escenario: el otro tono de la carátula, aclarado para que brille sobre oscuro.
  Color _acento2(PaletaPortada pal) => Color.lerp(pal.contraste, Colors.white, 0.3)!;

  Widget _cabecera(BuildContext context, String url) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 6, 4),
      child: Row(children: [
        IconButton(
          tooltip: 'Cerrar',
          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(7),
            boxShadow: const [BoxShadow(color: Color(0x55000000), blurRadius: 10, offset: Offset(0, 3))],
          ),
          child: Portada(url: url, lado: 42, radio: 7),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text('${_pista['titulo'] ?? ''}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
            Text('${_pista['artista'] ?? ''}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: Color(0xB3FFFFFF))),
            if (_previa)
              const Text('Vista previa · para donadores',
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFFFFD84A))),
          ]),
        ),
        // la letra con efectos: el mismo verso, solo, enorme y con estilos para elegir
        IconButton(
          tooltip: 'Letra con efectos',
          icon: const Icon(Icons.auto_awesome_rounded),
          onPressed: () => LetraEscenaPagina.abrir(context, _pista, letra: _letra),
        ),
      ]),
    );
  }

  /// Corregir la letra, traducirla y elegir su diseño, sin salir.
  /// En pantallas angostas (320 px) los tres botones pasan a dos filas en vez de desbordar.
  Widget _herramientas() => Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 6, children: [
        BotonSincronia(pista: _pista, letra: _letra, compacto: true),
        const BotonTraducir(compacto: true),
        const BotonDisenoLetra(compacto: true),
      ]);

  Widget _cuerpo(BuildContext context, Reproductor r, PaletaPortada pal, bool ahorro) {
    final l = _letra;
    if (l == null) return const Center(child: CircularProgressIndicator(color: Colors.white));
    final texto = '${l['texto'] ?? ''}';
    if (_items.isEmpty) {
      if (texto.isEmpty) {
        return const Center(
            child: Padding(
          padding: EdgeInsets.all(28),
          child: Text('No hay letra para esta canción.',
              textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 20)),
        ));
      }
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(26, 8, 26, 200),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _herramientas(),
          const SizedBox(height: 10),
          const Text('Esta letra no trae tiempos, por eso no avanza sola.',
              style: TextStyle(fontSize: 13, color: Color(0xCCFFFFFF))),
          const SizedBox(height: 14),
          Text(texto, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, height: 1.35, letterSpacing: -0.4)),
        ]),
      );
    }
    if (_escenario) return _escenarioVista(r, pal, ahorro);
    return LayoutBuilder(builder: (context, c) {
      // el texto se lee como en Apple Music: grande y a la izquierda; en tablets, en una columna cómoda
      final columna = math.min(c.maxWidth, 720.0);
      final grande = (columna * 0.078).clamp(24.0, 40.0);
      final lateral = math.max(26.0, (c.maxWidth - columna) / 2 + 26);
      return NotificationListener<UserScrollNotification>(
        onNotification: _alDesplazar,
        child: ValueListenableBuilder<LetraAspecto>(
          valueListenable: LetraAspecto.actual,
          builder: (context, aspecto, _) => ValueListenableBuilder<bool>(
            valueListenable: _explorando,
            builder: (context, explorando, _) => ValueListenableBuilder<int>(
              valueListenable: _actual,
              builder: (context, actual, _) => ListView.builder(
                controller: _scroll,
                padding: EdgeInsets.fromLTRB(lateral, c.maxHeight * 0.28, lateral, c.maxHeight * 0.62),
                itemCount: _items.length,
                itemBuilder: (_, i) => _fila(i, actual, aspecto, grande, r, pal,
                    explorando: explorando, desenfocar: !ahorro && !_quieto && !aspecto.simple),
              ),
            ),
          ),
        ),
      );
    });
  }

  /// El verso [k] para el escenario: lo grande (o su pronunciación o traducción), lo de debajo y sus tiempos.
  VersoEscenario _versoEscenario(int k) {
    final original = _ls[k].$2;
    final (texto, debajo) =
        elegirCapas(original, k < _pron.length ? _pron[k] : '', k < _trad.length ? _trad[k] : '', _s!.ajustes);
    final inicio = _ls[k].$1;
    final i = _items.indexWhere((x) => x.linea == k);
    final siguiente = k + 1 < _ls.length ? _ls[k + 1].$1 : inicio + 6000;
    final fin = i >= 0 ? math.max(_items[i].fin, inicio + 600) : math.min(siguiente, inicio + 1500 + texto.length * 85);
    final rel = texto == original && _pal != null && k < _pal!.length ? _pal![k] : null;
    return VersoEscenario(
        texto: texto, inicio: inicio, fin: fin, debajo: debajo, palabras: rel == null ? null : absolutas(inicio, rel));
  }

  Widget _escenarioVista(Reproductor r, PaletaPortada pal, bool ahorro) {
    return ValueListenableBuilder<LetraAspecto>(
      valueListenable: LetraAspecto.actual,
      builder: (context, aspecto, _) => ValueListenableBuilder<bool>(
        valueListenable: _controles,
        builder: (context, ver, _) => ValueListenableBuilder<double>(
          valueListenable: _altoPanel,
          builder: (context, alto, _) => EscenarioKaraoke(
            items: _items,
            versoDe: _versoEscenario,
            ms: _ms,
            actual: _actual,
            estilo: aspecto.conFuente(const TextStyle(color: Colors.white)),
            acento: pal.acento,
            acento2: _acento2(pal),
            quieto: _quieto,
            ahorro: ahorro,
            reservaArriba: _microEncendido ? 70 : 8,
            reservaAbajo: ver ? alto : 24,
            ritmoDe: _ritmo,
            duracionMs: r.duracion.value.inMilliseconds,
            avisos: _avisos,
            firma: '${_trad.length}|${_pron.length}|${_s!.ajustes.sino(ajTraduccion)}|${_s!.ajustes.sino(ajPronunciacion)}|${aspecto.hashCode}',
          ),
        ),
      ),
    );
  }

  Widget _fila(int i, int actual, LetraAspecto aspecto, double grande, Reproductor r, PaletaPortada pal,
      {required bool explorando, required bool desenfocar}) {
    final it = _items[i];
    final d = actual < 0 ? i + 1 : i - actual;
    final esta = d == 0;
    final duracion = _quieto ? Duration.zero : const Duration(milliseconds: 380);
    Widget fila;
    if (it.pausa) {
      fila = PuntosPausa(
        inicio: it.inicio,
        fin: it.fin,
        activa: esta,
        ms: _ms,
        tamano: (grande * 0.42).clamp(10.0, 17.0),
        quieto: _quieto,
      );
    } else {
      final k = it.linea!;
      final original = _ls[k].$2;
      // lo grande: el verso (o su pronunciación o traducción si se apagó el original); debajo, lo demás
      final (texto, debajo) =
          elegirCapas(original, k < _pron.length ? _pron[k] : '', k < _trad.length ? _trad[k] : '', _s!.ajustes);
      final tenue = explorando ? 0.62 : (d.abs() == 1 ? 0.42 : (d.abs() <= 3 ? 0.3 : 0.22));
      final estilo = TextStyle(
        fontSize: grande,
        fontWeight: FontWeight.w800,
        height: 1.18,
        letterSpacing: -0.6,
        color: esta ? Colors.white : Colors.white.withValues(alpha: tenue),
      );
      Widget linea;
      if (esta) {
        final inicio = _ls[k].$1;
        final siguiente = k + 1 < _ls.length ? _ls[k + 1].$1 : inicio + 5000;
        final fin = inicio + (siguiente - inicio).clamp(600, 1500 + texto.length * 85);
        // palabra a palabra si la letra trae el tiempo de cada una (y se ve el original)
        final rel = texto == original && _pal != null && k < _pal!.length ? _pal![k] : null;
        final palabras = rel == null ? null : absolutas(inicio, rel);
        linea = aspecto.estilo == 'clasica'
            // el de Apple Music: blanco pleno que avanza sobre el mismo blanco, más tenue
            ? LineaKaraoke(
                texto: texto,
                estilo: aspecto.conFuente(estilo),
                inicio: inicio,
                fin: fin,
                r: r,
                hecho: Colors.white,
                falta: const Color(0x61FFFFFF),
                adelanto: _adelanto,
                alineacion: TextAlign.start,
                palabras: palabras)
            // otro diseño elegido en Ajustes › Letra: se respeta
            : LineaLetraActiva(
                aspecto: aspecto, texto: texto, estilo: estilo, inicio: inicio, fin: fin, r: r, acento: pal.acento,
                hecho: Color.lerp(Colors.white, pal.acento, 0.55)!, porVenir: const Color(0x99FFFFFF),
                adelanto: _adelanto, alinear: TextAlign.start, palabras: palabras);
      } else {
        linea = LineaLetra(aspecto: aspecto, texto: texto, estilo: estilo, alinear: TextAlign.start);
      }
      // modo aprender: tocar una palabra enseña qué significa (y no salta la canción)
      linea = ToqueDePalabra(texto: texto, estilo: aspecto.conFuente(estilo), alinear: TextAlign.start, child: linea);
      if (esta && debajo.isNotEmpty) {
        linea = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          linea,
          const SizedBox(height: 6),
          DebajoDelVerso(capas: debajo, color: Colors.white, tamano: grande * 0.5, alinear: TextAlign.start),
        ]);
      }
      // lo que no suena, algo desenfocado (más cuanto más lejos); se aclara al recorrer la letra
      // (solo las tres de cada lado: como mucho seis capas con desenfoque, las lejanas ya van muy tenues)
      final sigma = desenfocar && !esta && !explorando && d.abs() <= 3 ? d.abs() * 0.75 : 0.0;
      fila = TweenAnimationBuilder<double>(
        tween: Tween(end: sigma),
        duration: duracion,
        curve: Curves.easeOut,
        child: linea,
        builder: (_, s, hijo) => ImageFiltered(
          enabled: s > 0.05,
          imageFilter: ui.ImageFilter.blur(sigmaX: s, sigmaY: s, tileMode: TileMode.decal),
          child: hijo,
        ),
      );
      fila = AnimatedScale(
        scale: esta ? 1.0 : 0.965,
        alignment: Alignment.centerLeft,
        duration: duracion,
        curve: Curves.easeOutCubic,
        child: fila,
      );
    }
    return GestureDetector(
      key: _llaves[i],
      behavior: HitTestBehavior.opaque,
      onTap: () => _saltarA(it),
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: grande * 0.36),
        child: Align(alignment: Alignment.centerLeft, child: RepaintBoundary(child: fila)),
      ),
    );
  }

  Widget _panel(BuildContext context, Reproductor r, PaletaPortada pal, bool sonando) {
    final duracion = _quieto ? Duration.zero : const Duration(milliseconds: 280);
    final tam = MediaQuery.sizeOf(context);
    final horizontal = tam.width > tam.height;
    Widget consola(bool enFila) => ConsolaKaraoke(
          enFila: enFila,
          escenario: _escenario,
          alVista: () => _ponerVista(!_escenario),
          voz: _voz,
          tono: _tono,
          alVoz: _abrirVozYTono,
          micro: _microEncendido,
          alMicro: () => unawaited(_alternarMicro()),
          conMicro: MicrofonoKaraoke.disponible(),
          candado: _previa,
          acento: pal.acento,
        );
    _medirPanel();
    // el velo de abajo no atrapa toques: entre botón y botón se puede tocar la letra que hay detrás
    final panel = Stack(key: _llavePanel, children: [
      const Positioned.fill(
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x00000000), Color(0x99000000), Color(0xD9000000)],
                stops: [0, 0.32, 1],
              ),
            ),
          ),
        ),
      ),
      Padding(
        padding: EdgeInsets.fromLTRB(18, horizontal ? 12 : 28, 18, horizontal ? 2 : 8),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (_items.isNotEmpty && !horizontal) ...[_herramientas(), const SizedBox(height: 10)],
          if (_items.isNotEmpty && !horizontal) ...[Center(child: consola(false)), const SizedBox(height: 6)],
          RepaintBoundary(child: _BarraKaraoke(r: r)),
          const SizedBox(height: 2),
          Row(children: [
            SizedBox(
              width: 66,
              height: 64,
              child: FittedBox(
                alignment: Alignment.bottomLeft,
                fit: BoxFit.scaleDown,
                child: MascotaSuelta(r: r, alto: 64, animo: AnimoMascota.cantar, colorNotas: pal.acento, ritmoDe: _ritmo),
              ),
            ),
            Expanded(
              // en 320 px los tres botones se achican un poco en vez de desbordar
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                // en horizontal, los mandos del karaoke van en la misma fila (no queda alto para dos)
                if (_items.isNotEmpty && horizontal) ...[consola(true), const SizedBox(width: 18)],
                IconButton(iconSize: 32, tooltip: 'Anterior', icon: const Icon(Icons.skip_previous_rounded), onPressed: r.anterior),
                const SizedBox(width: 6),
                IconButton.filled(
                  iconSize: 34,
                  tooltip: sonando ? 'Pausa' : 'Reproducir',
                  style: IconButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black),
                  icon: Icon(sonando ? Icons.pause_rounded : Icons.play_arrow_rounded),
                  onPressed: r.alternar,
                ),
                const SizedBox(width: 6),
                IconButton(iconSize: 32, tooltip: 'Siguiente', icon: const Icon(Icons.skip_next_rounded), onPressed: r.siguiente),
                ]),
              ),
            ),
            SizedBox(width: 66, child: _bajarVoz(r, pal)),
          ]),
        ]),
      ),
    ]);
    return ValueListenableBuilder<bool>(
      valueListenable: _controles,
      child: panel,
      builder: (_, ver, hijo) => IgnorePointer(
        ignoring: !ver,
        child: AnimatedSlide(
          offset: ver ? Offset.zero : const Offset(0, 0.12),
          duration: duracion,
          curve: Curves.easeOutCubic,
          child: AnimatedOpacity(opacity: ver ? 1 : 0, duration: duracion, child: hijo),
        ),
      ),
    );
  }

  /// «Bajar la voz»: solo si el motor puede (no se inventa donde no se puede).
  Widget _bajarVoz(Reproductor r, PaletaPortada pal) {
    if (!r.puedeBajarVoz) return const SizedBox.shrink();
    final activa = r.bajarVoz;
    return Tooltip(
      message: 'Baja lo que suena al centro del estéreo, donde suele ir la voz',
      child: InkResponse(
        onTap: () async {
          await r.ponerBajarVoz(!activa);
          if (mounted) setState(() {});
        },
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(activa ? Icons.mic_off_rounded : Icons.mic_rounded, size: 26, color: activa ? pal.acento : Colors.white),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text('Bajar la voz',
                style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: activa ? pal.acento : Colors.white70)),
          ),
        ]),
      ),
    );
  }
}

/// La barra de avance del karaoke: fina, con los tiempos debajo; se arrastra o se toca para ir a
/// otro momento. Solo ella escucha la posición.
class _BarraKaraoke extends StatefulWidget {
  const _BarraKaraoke({required this.r});
  final Reproductor r;

  @override
  State<_BarraKaraoke> createState() => _BarraKaraokeState();
}

class _BarraKaraokeState extends State<_BarraKaraoke> {
  double? _arrastre;

  static String _mmss(int ms) {
    final s = (ms / 1000).floor().clamp(0, 1 << 30);
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  void _ir(double f) {
    final total = widget.r.duracion.value.inMilliseconds;
    if (total <= 0) return;
    unawaited(widget.r.buscar(Duration(milliseconds: (f.clamp(0.0, 1.0) * total).round())).catchError((_) {}));
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final ancho = c.maxWidth;
      double fDe(double x) => ancho <= 0 ? 0 : (x / ancho).clamp(0.0, 1.0);
      return Semantics(
        label: 'Avance de la canción',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => _ir(fDe(d.localPosition.dx)),
          onHorizontalDragStart: (d) => setState(() => _arrastre = fDe(d.localPosition.dx)),
          onHorizontalDragUpdate: (d) => setState(() => _arrastre = fDe(d.localPosition.dx)),
          onHorizontalDragEnd: (_) {
            final f = _arrastre;
            setState(() => _arrastre = null);
            if (f != null) _ir(f);
          },
          onHorizontalDragCancel: () => setState(() => _arrastre = null),
          child: ValueListenableBuilder<Duration>(
            valueListenable: widget.r.posicion,
            builder: (_, p, _) {
              final total = widget.r.duracion.value.inMilliseconds;
              final f = _arrastre ?? (total <= 0 ? 0.0 : (p.inMilliseconds / total).clamp(0.0, 1.0));
              final ms = _arrastre != null ? (f * total).round() : p.inMilliseconds;
              final tiempo = TextStyle(
                  fontSize: 11, fontWeight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.6),
                  fontFeatures: const [ui.FontFeature.tabularFigures()]);
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  SizedBox(
                    height: 6,
                    width: double.infinity,
                    child: Stack(children: [
                      Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.22), borderRadius: BorderRadius.circular(3)),
                        ),
                      ),
                      FractionallySizedBox(
                        widthFactor: f,
                        heightFactor: 1,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: _arrastre != null ? 1 : 0.85),
                              borderRadius: BorderRadius.circular(3)),
                        ),
                      ),
                    ]),
                  ),
                  const SizedBox(height: 5),
                  Row(children: [
                    Text(_mmss(ms), style: tiempo),
                    const Spacer(),
                    Text(total <= 0 ? '' : '-${_mmss(total - ms)}', style: tiempo),
                  ]),
                ]),
              );
            },
          ),
        ),
      );
    });
  }
}
