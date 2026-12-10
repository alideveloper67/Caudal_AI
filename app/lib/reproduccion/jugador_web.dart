import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart' show TargetPlatform, debugPrint, defaultTargetPlatform;
import 'package:media_kit/media_kit.dart' show PlayerLog;
import 'package:media_kit_video/media_kit_video.dart' show VideoController;
import 'package:web/web.dart' as web;

import '../nucleo/streams.dart';
import 'audio_youtube_web.dart';
import 'jugador.dart';
import 'jugador_audio_web.dart';

/// El motor de la versión web de Caudal.
///
/// Las canciones de YouTube suenan con un `<audio>` que pide el sonido a
/// /api/audio (audio_youtube_web.dart): sigue con el teléfono bloqueado y lleva
/// los controles a la pantalla de bloqueo. Sobre la portada se ve la miniatura
/// del video con «Ver video», que pasa la canción al reproductor oficial de
/// YouTube incrustado (un iframe: en el teléfono se pausa al bloquearlo, por
/// eso al ocultarse la página se vuelve solo al `<audio>`). El iframe es
/// también el respaldo si /api/audio no puede con una canción.

bool get esJugadorWeb => true;

/// ¿La canción de YouTube que suena va por el `<audio>`? (sesion_medios_web.dart:
/// entonces lleva título, carátula y botones a la pantalla de bloqueo)
bool youtubePorAudio = false;

final FusibleAudio _fusible = FusibleAudio();

/// El que quiso ver el video: las siguientes canciones también van en el
/// reproductor de YouTube (mientras la página se vea), hasta «Solo sonido».
bool _quiereVideo = false;

bool get _oculta => web.document.hidden;

bool get _esTelefono =>
    defaultTargetPlatform == TargetPlatform.android ||
    defaultTargetPlatform == TargetPlatform.iOS ||
    (defaultTargetPlatform == TargetPlatform.macOS && web.window.navigator.maxTouchPoints > 1);

bool get _esApple {
  final n = web.window.navigator;
  return n.vendor.contains('Apple') || defaultTargetPlatform == TargetPlatform.iOS;
}

String? _formato;
String get _formatoAudio => _formato ??= formatoAudioWeb(
    apple: _esApple, opus: web.HTMLAudioElement().canPlayType('audio/webm; codecs="opus"'));

final Set<_JugadorWeb> _motores = {};
bool _vigilandoVista = false;

/// Al bloquear el teléfono el iframe de YouTube se pausa: lo que suene en él
/// pasa al `<audio>` en el mismo punto.
void _vigilarVista() {
  if (_vigilandoVista) return;
  _vigilandoVista = true;
  web.document.addEventListener('visibilitychange', ((web.Event _) {
    if (!_oculta || !_esTelefono) return;
    for (final m in _motores.toList()) {
      m._alOcultarse();
    }
  }).toJS);
}

Jugador crearJugador() => _JugadorWeb();

void medirEspectro(bool si) => JugadorAudio.medir(si);
(List<int>, double)? leerEspectro() => JugadorAudio.espectro();

Jugador crearJugadorAparte() => JugadorAudio(secundario: true);

// ------------------------------------------------------------ el recuadro

web.HTMLDivElement? _caja;
bool _grande = false;

web.HTMLDivElement _contenedor() {
  final ya = _caja;
  if (ya != null) return ya;
  final c = web.document.createElement('div') as web.HTMLDivElement;
  c.id = 'caudal-video';
  _estiloCaja(c);
  web.document.body!.append(c);
  _caja = c;
  c.append(_crearPortada());
  c.append(_crearBotonSonido());
  // mientras se escribe (chat, buscador...), el recuadro se aparta para no
  // tapar la barra de escribir; la musica sigue sonando
  web.document.addEventListener('focusin', ((web.Event e) {
    final t = e.target;
    if (t != null && _esCampo(t as web.Element)) {
      _escribiendo = true;
      _estiloCaja(c);
    }
  }).toJS);
  web.document.addEventListener('focusout', ((web.Event e) {
    _escribiendo = false;
    Future<void>.delayed(const Duration(milliseconds: 150), () => _estiloCaja(c));
  }).toJS);
  return c;
}

bool _escribiendo = false;

bool _esCampo(web.Element el) {
  final tag = el.tagName.toUpperCase();
  return tag == 'INPUT' || tag == 'TEXTAREA';
}

void _estiloCaja(web.HTMLDivElement c) {
  final s = c.style;
  // escribiendo (y fuera del reproductor) se esconde sin parar la musica
  s.opacity = _escribiendo && _hueco == null ? '0' : '1';
  s.pointerEvents = _escribiendo && _hueco == null ? 'none' : 'auto';
  s.position = 'fixed';
  s.zIndex = '20';
  s.overflow = 'hidden';
  s.background = '#000';
  s.borderRadius = '14px';
  s.boxShadow = '0 18px 40px rgba(0,0,0,.55)';
  final h = _hueco;
  if (h != null && !_grande) {
    s.transition = 'none';
    s.left = '${h.$1}px';
    s.top = '${h.$2}px';
    s.width = '${h.$3}px';
    s.height = '${h.$4}px';
    s.right = 'auto';
    s.bottom = 'auto';
    s.transform = 'none';
    s.borderRadius = '10px';
    return;
  }
  s.borderRadius = '14px';
  s.transition = 'all .25s ease';
  if (_grande) {
    s.left = '50%';
    s.right = 'auto';
    s.top = '72px';
    s.bottom = 'auto';
    s.width = 'min(92vw, 960px)';
    s.height = 'calc(min(92vw, 960px) * 0.5625)';
    s.transform = 'translateX(-50%)';
  } else {
    s.left = 'auto';
    s.right = '16px';
    s.top = 'auto';
    s.bottom = '148px';
    s.width = '224px';
    s.height = '126px';
    s.transform = 'none';
  }
}

/// Pone el recuadro justo encima de un hueco de la pantalla (la portada del
/// reproductor); null lo devuelve a la esquina.
(double, double, double, double)? _hueco;

void colocarVideo(double? x, double? y, double? ancho, double? alto) {
  _hueco = x == null ? null : (x, y!, ancho!, alto!);
  final c = _caja;
  if (c != null) _estiloCaja(c);
  _pintarModo();
}

// ------------------------------------------------------------ qué enseña el recuadro

enum _Caja { nada, video, portada }

_Caja _modoCaja = _Caja.nada;

/// El motor que manda en el recuadro (a quien le hablan sus botones).
_JugadorWeb? _duenoCaja;

/// Miniatura del video + «Ver video»: lo que se ve sobre la portada cuando la
/// canción de YouTube suena por el `<audio>` (no hay video que enseñar).
web.HTMLDivElement? _portada;
web.HTMLButtonElement? _botonSonido;
String _idPortada = '';

web.HTMLDivElement _crearPortada() {
  final p = web.document.createElement('div') as web.HTMLDivElement;
  p.id = 'caudal-portada-yt';
  final s = p.style;
  s.position = 'absolute';
  s.inset = '0';
  s.display = 'none';
  s.alignItems = 'center';
  s.justifyContent = 'center';
  s.backgroundColor = '#000';
  s.backgroundSize = 'cover';
  s.backgroundPosition = 'center';
  s.zIndex = '2';
  final b = web.document.createElement('button') as web.HTMLButtonElement;
  b.textContent = '▶  Ver video';
  b.setAttribute('aria-label', 'Ver el video de esta canción');
  _estiloBoton(b);
  b.addEventListener('click', ((web.Event e) {
    e.stopPropagation();
    _duenoCaja?._aVideo();
  }).toJS);
  p.append(b);
  _portada = p;
  return p;
}

web.HTMLButtonElement _crearBotonSonido() {
  final b = web.document.createElement('button') as web.HTMLButtonElement;
  b.textContent = '♪ Solo sonido';
  b.title = 'Sigue sonando con la pantalla bloqueada';
  b.setAttribute('aria-label', 'Escuchar solo el sonido (sigue con la pantalla bloqueada)');
  _estiloBoton(b);
  final s = b.style;
  s.position = 'absolute';
  s.left = '6px';
  s.top = '6px';
  s.padding = '4px 10px';
  s.fontSize = '12px';
  s.zIndex = '3';
  s.display = 'none';
  b.addEventListener('click', ((web.Event e) {
    e.stopPropagation();
    _duenoCaja?._aSonido(porToque: true);
  }).toJS);
  _botonSonido = b;
  return b;
}

void _estiloBoton(web.HTMLButtonElement b) {
  final s = b.style;
  s.border = '0';
  s.borderRadius = '999px';
  s.padding = '9px 18px';
  s.background = 'rgba(6,7,10,.78)';
  s.color = '#F3F5F9';
  s.fontFamily = 'system-ui, sans-serif';
  s.fontSize = '14px';
  s.fontWeight = '600';
  s.cursor = 'pointer';
  s.boxShadow = '0 6px 18px rgba(0,0,0,.45)';
}

void _pintarModo() {
  final c = _caja;
  if (c == null) return;
  final p = _portada;
  final b = _botonSonido;
  switch (_modoCaja) {
    case _Caja.nada:
      c.style.display = 'none';
    case _Caja.video:
      c.style.display = 'block';
      p?.style.display = 'none';
      b?.style.display = _fusible.abierto ? 'none' : 'block';
    case _Caja.portada:
      // sin hueco (fuera del reproductor) no hay nada que enseñar
      c.style.display = _hueco != null && !_grande ? 'block' : 'none';
      p?.style.display = 'flex';
      b?.style.display = 'none';
  }
}

void _mostrarPortada(_JugadorWeb dueno, String id) {
  _contenedor();
  _duenoCaja = dueno;
  _modoCaja = _Caja.portada;
  if (id != _idPortada) {
    _idPortada = id;
    _portada?.style.backgroundImage = 'url("https://i.ytimg.com/vi/$id/hqdefault.jpg")';
  }
  _pintarModo();
}

void mostrarVideoGrande(bool grande) {
  _grande = grande;
  // «Ver el video en grande» mientras suena solo el sonido: primero el video
  if (grande && _modoCaja == _Caja.portada) _duenoCaja?._aVideo();
  final c = _caja;
  if (c != null) _estiloCaja(c);
  _pintarModo();
}

void ocultarVideo(bool oculto) {
  final c = _caja;
  if (c != null) c.style.visibility = oculto ? 'hidden' : 'visible';
}

// ------------------------------------------------------------ la API de YouTube

Completer<void>? _cargando;

Future<void> _api() {
  final ya = _cargando;
  if (ya != null) return ya.future;
  final c = Completer<void>();
  _cargando = c;
  if (globalContext.has('YT') && (globalContext['YT'] as JSObject).has('Player')) {
    c.complete();
    return c.future;
  }
  globalContext['onYouTubeIframeAPIReady'] = (() {
    if (!c.isCompleted) c.complete();
  }).toJS;
  final s = web.document.createElement('script') as web.HTMLScriptElement;
  s.src = 'https://www.youtube.com/iframe_api';
  web.document.head!.append(s);
  return c.future;
}

int _contador = 0;

/// El motor de la web: todo suena con el `<audio>` del navegador (las de YouTube
/// pidiendo el sonido a /api/audio); el reproductor oficial de YouTube solo para
/// ver el video o si /api/audio no puede con la canción.
class _JugadorWeb implements Jugador {
  _JugadorWeb() {
    _unir(_yt);
    _unir(_audio);
    _audio.stream.playing.listen((s) {
      if (!s || !identical(_activo, _audio)) return;
      if (_idYt.isNotEmpty) {
        // YouTube por el <audio>: sobre la portada, su miniatura y «Ver video»
        _sono = true;
        _fusible.bien();
        youtubePorAudio = true;
        _mostrarPortada(this, _idYt);
      } else {
        // suena lo propio: no hay video que enseñar
        _duenoCaja = this;
        youtubePorAudio = false;
        _modoCaja = _Caja.nada;
        _pintarModo();
      }
    });
    _yt.stream.playing.listen((s) {
      if (s && identical(_activo, _yt)) {
        _duenoCaja = this;
        youtubePorAudio = false;
      }
    });
    _motores.add(this);
    _vigilarVista();
  }

  final _JugadorYouTube _yt = _JugadorYouTube();
  final JugadorAudio _audio = JugadorAudio();
  late Jugador _activo = _yt;

  /// El video de YouTube que suena por el <audio> ('' si lo que suena no es de YouTube
  /// o va por el reproductor oficial).
  String _idYt = '';
  int _reintentos = 0;
  bool _sono = false;
  bool _quierePlay = true;

  /// Cambia con cada canción y cada cambio de motor: lo que llega tarde se descarta.
  int _vuelta = 0;
  Timer? _vigia;

  final _pos = StreamController<Duration>.broadcast();
  final _dur = StreamController<Duration>.broadcast();
  final _sonando = StreamController<bool>.broadcast();
  final _esperando = StreamController<bool>.broadcast();
  final _fin = StreamController<bool>.broadcast();
  final _error = StreamController<String>.broadcast();
  final _log = StreamController<PlayerLog>.broadcast();

  /// Solo se oye lo que cuenta el que está sonando.
  void _unir(Jugador j) {
    void pasar<T>(Stream<T> de, StreamController<T> a) => de.listen((x) {
          if (identical(j, _activo) && !a.isClosed) a.add(x);
        });
    pasar(j.stream.position, _pos);
    pasar(j.stream.duration, _dur);
    pasar(j.stream.playing, _sonando);
    pasar(j.stream.buffering, _esperando);
    pasar(j.stream.completed, _fin);
    pasar(j.stream.log, _log);
    j.stream.error.listen((e) {
      if (!identical(j, _activo) || _error.isClosed) return;
      // los fallos del <audio> se intentan arreglar aquí antes de contárselos al reproductor
      if (identical(j, _audio) && _arreglar(e)) return;
      _error.add(e);
    });
  }

  @override
  late final FlujosJugador stream = FlujosJugador(
    position: _pos.stream, duration: _dur.stream, playing: _sonando.stream, buffering: _esperando.stream,
    completed: _fin.stream, error: _error.stream, log: _log.stream,
  );

  @override
  EstadoJugador get state => _activo.state;

  @override
  VideoController? get video => null;

  void _cambiarA(Jugador nuevo) {
    if (identical(nuevo, _activo)) return;
    final viejo = _activo;
    _activo = nuevo;
    unawaited(viejo.stop());
  }

  @override
  Future<void> open(Fuente f, {Duration? inicio, bool play = true}) async {
    _vuelta++;
    _vigia?.cancel();
    _reintentos = 0;
    _sono = false;
    _quierePlay = play;
    final id = idDeFuenteWeb(f.url);
    if (id.isEmpty) {
      _idYt = '';
      _cambiarA(_audio);
      await _audio.open(f, inicio: inicio, play: play);
      return;
    }
    // el video solo si se pidió y la página se ve (oculta, el iframe del teléfono no suena)
    final iframe = _fusible.abierto || (_quiereVideo && !_oculta);
    if (iframe) {
      _idYt = '';
      _cambiarA(_yt);
      _verRecuadro();
      await _yt.open(f, inicio: inicio, play: play);
      return;
    }
    await _abrirPorAudio(id, inicio, play);
  }

  Future<void> _abrirPorAudio(String id, Duration? inicio, bool play) async {
    final v = ++_vuelta;
    _idYt = id;
    _quierePlay = play;
    _cambiarA(_audio);
    youtubePorAudio = true;
    _mostrarPortada(this, id);
    await _audio.open(Fuente(url: urlAudioWeb(id, _formatoAudio), videoId: id), inicio: inicio, play: play);
    if (play) _vigilarArranque(v);
  }

  /// Si en un buen rato no llega nada que sonar (el servidor no contesta), la canción
  /// pasa al reproductor oficial en vez de quedarse cargando.
  void _vigilarArranque(int v) {
    _vigia?.cancel();
    _vigia = Timer(const Duration(seconds: 14), () {
      if (v != _vuelta || _idYt.isEmpty || _audio.conDatos || !_quierePlay) return;
      debugPrint('Caudal web: /api/audio no contestó a tiempo; sigue con el reproductor de YouTube');
      unawaited(_comprobarServidor(_idYt));
      _aIframe();
    });
  }

  /// Un fallo del <audio>: true si se arregla aquí (el reproductor no se entera).
  bool _arreglar(String e) {
    final codigo = _audio.ultimoError;
    if (_idYt.isEmpty) {
      // Comunidad, Audius...: un corte de red a mitad se retoma donde iba (enlace nuevo)
      final url = _audio.direccion;
      if (codigo == 2 && url.startsWith('http') && _reintentos < 2) {
        final v = _vuelta;
        final donde = _audio.state.position;
        final sonaba = _quierePlay;
        Timer(esperaReintento(_reintentos++), () {
          if (v == _vuelta) unawaited(_audio.open(Fuente(url: url, archivo: url), inicio: donde, play: sonaba));
        });
        return true;
      }
      return false;
    }
    final id = _idYt;
    final accion = decidirFallo(codigo: codigo, sono: _sono, reintentos: _reintentos);
    debugPrint('Caudal web: el sonido de $id falló ($codigo, $e) → ${accion.name}');
    if (accion == AccionFallo.reintentar) {
      final v = _vuelta;
      final donde = _audio.state.position;
      final espera = esperaReintento(_reintentos++);
      _esperando.add(true);
      Timer(espera, () async {
        if (v != _vuelta || _idYt != id) return;
        final n = ++_vuelta;
        await _audio.open(Fuente(url: urlAudioWeb(id, _formatoAudio), videoId: id), inicio: donde, play: _quierePlay);
        if (_quierePlay) _vigilarArranque(n);
      });
      return true;
    }
    if (!_sono) unawaited(_comprobarServidor(id));
    _aIframe();
    return true;
  }

  /// ¿Falló el servidor o solo esa canción? Si es el servidor, un rato sin pedirle nada.
  Future<void> _comprobarServidor(String id) async {
    int? estado;
    try {
      final cab = JSObject()..['range'] = 'bytes=0-1'.toJS;
      final init = web.RequestInit(headers: cab, cache: 'no-store');
      final r = await web.window.fetch(urlAudioWeb(id, _formatoAudio).toJS, init).toDart
          .timeout(const Duration(seconds: 10));
      estado = r.status;
    } catch (_) {}
    if (estado == 206 || estado == 200) return;
    if (falloDelServidor(estado)) {
      debugPrint('Caudal web: /api/audio no responde ($estado); 10 min con el reproductor de YouTube');
      _fusible.saltar();
    }
  }

  /// La canción sigue en el reproductor oficial de YouTube, en el mismo punto.
  void _aIframe() {
    final id = _idYt;
    if (id.isEmpty) return;
    _vuelta++;
    _vigia?.cancel();
    final donde = _audio.state.position;
    _idYt = '';
    youtubePorAudio = false;
    _esperando.add(true);
    _cambiarA(_yt);
    _verRecuadro();
    unawaited(_yt.open(Fuente(url: 'yt:$id'), inicio: donde, play: _quierePlay));
  }

  /// El reproductor de YouTube se crea y suena a la vista (como siempre): dentro de
  /// un recuadro oculto el navegador puede no dejarlo arrancar.
  void _verRecuadro() {
    _contenedor();
    _duenoCaja = this;
    _modoCaja = _Caja.video;
    _pintarModo();
  }

  /// «Ver video»: del <audio> al reproductor de YouTube (lo pidió con un toque).
  void _aVideo() {
    if (_idYt.isEmpty) return;
    _quiereVideo = true;
    _quierePlay = _audio.state.playing || _quierePlay;
    _aIframe();
  }

  /// Del reproductor de YouTube al <audio>, en el mismo punto.
  void _aSonido({bool porToque = false}) {
    if (!identical(_activo, _yt) || _fusible.abierto) return;
    final id = _yt.idActual;
    if (id.isEmpty) return;
    if (porToque) _quiereVideo = false;
    final donde = _yt.state.position;
    final sonaba = _yt.state.playing || _yt.state.buffering;
    _esperando.add(true);
    unawaited(_abrirPorAudio(id, donde, sonaba));
  }

  /// La página se ocultó en el teléfono (pantalla bloqueada, otra app): lo que suena en
  /// el iframe pasa al <audio>, que sí sigue.
  void _alOcultarse() {
    if (!identical(_activo, _yt) || _fusible.abierto) return;
    if (!_yt.state.playing && !_yt.state.buffering) return;
    debugPrint('Caudal web: página oculta; YouTube pasa al <audio>');
    _aSonido();
  }

  @override
  Future<void> play() async {
    _quierePlay = true;
    if (identical(_activo, _audio) && _idYt.isNotEmpty && !_audio.conDatos) _vigilarArranque(_vuelta);
    await _activo.play();
  }

  @override
  Future<void> pause() async {
    _quierePlay = false;
    await _activo.pause();
  }

  @override
  Future<void> playOrPause() => _activo.state.playing ? pause() : play();
  @override
  Future<void> seek(Duration d) => _activo.seek(d);

  @override
  Future<void> setVolume(double v) async {
    await _yt.setVolume(v);
    await _audio.setVolume(v);
  }

  @override
  Future<void> setRate(double v) async {
    await _yt.setRate(v);
    await _audio.setRate(v);
  }

  @override
  Future<void> stop() async {
    _vuelta++;
    _vigia?.cancel();
    _idYt = '';
    await _activo.stop();
  }

  @override
  Future<void> dispose() async {
    _motores.remove(this);
    _vigia?.cancel();
    if (identical(_duenoCaja, this)) _duenoCaja = null;
    await _yt.dispose();
    await _audio.dispose();
    for (final c in [_pos, _dur, _sonando, _esperando, _fin, _error, _log]) {
      await c.close();
    }
  }

  @override
  Future<void> setProperty(String clave, String valor) => _audio.setProperty(clave, valor);
  @override
  Future<String?> getProperty(String clave) => _activo.getProperty(clave);
  @override
  Future<void> command(List<String> orden) async {}
}

class _JugadorYouTube implements Jugador {
  _JugadorYouTube();

  final _pos = StreamController<Duration>.broadcast();
  final _dur = StreamController<Duration>.broadcast();
  final _sonando = StreamController<bool>.broadcast();
  final _esperando = StreamController<bool>.broadcast();
  final _fin = StreamController<bool>.broadcast();
  final _error = StreamController<String>.broadcast();
  final _log = StreamController<PlayerLog>.broadcast();

  JSObject? _yt;
  web.HTMLDivElement? _div;
  Completer<void>? _listo;
  Timer? _reloj;
  final _estado = _EstadoYouTube();
  double _volumen = 100;
  double _velocidad = 1;
  String _id = '';

  @override
  late final FlujosJugador stream = FlujosJugador(
    position: _pos.stream, duration: _dur.stream, playing: _sonando.stream, buffering: _esperando.stream,
    completed: _fin.stream, error: _error.stream, log: _log.stream,
  );

  @override
  EstadoJugador get state => _estado;

  @override
  VideoController? get video => null;

  Future<void> _preparar(String id, Duration? inicio, bool play) async {
    await _api();
    if (_yt != null) return;
    final caja = _contenedor();
    final div = web.document.createElement('div') as web.HTMLDivElement;
    div.id = 'caudal-yt-${_contador++}';
    div.style.position = 'absolute';
    div.style.inset = '0';
    caja.append(div);
    _div = div;
    final listo = Completer<void>();
    _listo = listo;
    final opciones = JSObject();
    opciones['width'] = '100%'.toJS;
    opciones['height'] = '100%'.toJS;
    opciones['videoId'] = id.toJS;
    final vars = JSObject();
    vars['playsinline'] = 1.toJS;
    vars['rel'] = 0.toJS;
    vars['autoplay'] = (play ? 1 : 0).toJS;
    if (inicio != null) vars['start'] = inicio.inSeconds.toJS;
    opciones['playerVars'] = vars;
    final eventos = JSObject();
    eventos['onReady'] = ((JSObject _) {
      if (!listo.isCompleted) listo.complete();
    }).toJS;
    eventos['onStateChange'] = ((JSObject e) => _alCambiar((e['data'] as JSNumber).toDartInt)).toJS;
    eventos['onError'] = ((JSObject e) => _alFallar((e['data'] as JSNumber).toDartInt)).toJS;
    opciones['events'] = eventos;
    final clase = (globalContext['YT'] as JSObject)['Player'] as JSFunction;
    _yt = clase.callAsConstructor<JSObject>(div.id.toJS, opciones);
    _id = id;
    await listo.future.timeout(const Duration(seconds: 20), onTimeout: () {});
    _llamar('setVolume', [_volumen.round().toJS]);
    _llamar('setPlaybackRate', [_velocidad.toJS]);
  }

  JSAny? _llamar(String metodo, [List<JSAny?> args = const []]) {
    final yt = _yt;
    if (yt == null || !(_listo?.isCompleted ?? false)) return null;
    try {
      return yt.callMethodVarArgs(metodo.toJS, args);
    } catch (_) {
      return null;
    }
  }

  double _numero(String metodo) {
    final r = _llamar(metodo);
    return r != null && r.isA<JSNumber>() ? (r as JSNumber).toDartDouble : 0;
  }

  void _alCambiar(int estado) {
    // -1 sin empezar, 0 terminó, 1 sonando, 2 en pausa, 3 cargando, 5 listo
    final sonando = estado == 1;
    if (_estado.playing != sonando) {
      _estado.playing = sonando;
      _sonando.add(sonando);
    }
    final esperando = estado == 3;
    if (_estado.buffering != esperando) {
      _estado.buffering = esperando;
      _esperando.add(esperando);
    }
    if (sonando) {
      _mostrarme();
      final d = _numero('getDuration');
      if (d > 0) _dur.add(Duration(milliseconds: (d * 1000).round()));
      _reloj ??= Timer.periodic(const Duration(milliseconds: 250), (_) => _tic());
    }
    if (estado == 0) {
      _reloj?.cancel();
      _reloj = null;
      _fin.add(true);
    }
  }

  void _tic() {
    final t = _numero('getCurrentTime');
    final p = Duration(milliseconds: (t * 1000).round());
    _estado.position = p;
    _pos.add(p);
  }

  void _alFallar(int codigo) {
    final texto = switch (codigo) {
      2 => 'Video no válido',
      5 => 'El navegador no puede reproducir este video',
      100 => 'El video ya no existe o es privado',
      101 || 150 => 'El dueño no deja reproducir este video fuera de YouTube',
      _ => 'Error de YouTube ($codigo)',
    };
    _error.add(texto);
  }

  /// Solo se ve el que suena (hay dos motores para las transiciones).
  void _mostrarme() {
    final caja = _caja;
    if (caja == null) return;
    for (var i = 0; i < caja.children.length; i++) {
      final hijo = caja.children.item(i) as web.HTMLElement?;
      // solo los reproductores (la portada y el botón los lleva _pintarModo)
      if (hijo != null && hijo.id.startsWith('caudal-yt-')) hijo.style.visibility = 'hidden';
    }
    _div?.style.visibility = 'visible';
    _modoCaja = _Caja.video;
    _pintarModo();
  }

  @override
  Future<void> open(Fuente f, {Duration? inicio, bool play = true}) async {
    final id = f.url.startsWith('yt:') ? f.url.substring(3) : '';
    if (id.isEmpty) {
      _error.add('En la web solo suenan canciones de YouTube (no archivos del equipo).');
      return;
    }
    _estado.position = inicio ?? Duration.zero;
    if (_yt == null) {
      await _preparar(id, inicio, play);
      if (!play) _llamar('pauseVideo');
      return;
    }
    final arg = JSObject();
    arg['videoId'] = id.toJS;
    arg['startSeconds'] = ((inicio?.inMilliseconds ?? 0) / 1000).toJS;
    _id = id;
    _llamar(play ? 'loadVideoById' : 'cueVideoById', [arg]);
  }

  @override
  Future<void> play() async => _llamar('playVideo');
  @override
  Future<void> pause() async => _llamar('pauseVideo');
  @override
  Future<void> playOrPause() async => _estado.playing ? pause() : play();
  @override
  Future<void> seek(Duration d) async {
    _estado.position = d;
    _llamar('seekTo', [(d.inMilliseconds / 1000).toJS, true.toJS]);
  }

  @override
  Future<void> setVolume(double v) async {
    _volumen = v.clamp(0, 100).toDouble();
    _llamar('setVolume', [_volumen.round().toJS]);
  }

  @override
  Future<void> setRate(double v) async {
    _velocidad = v;
    _llamar('setPlaybackRate', [v.toJS]);
  }

  @override
  Future<void> stop() async {
    _reloj?.cancel();
    _reloj = null;
    _llamar('stopVideo');
    _id = '';
  }

  @override
  Future<void> dispose() async {
    await stop();
    _llamar('destroy');
    _div?.remove();
    for (final c in [_pos, _dur, _sonando, _esperando, _fin, _error, _log]) {
      await c.close();
    }
  }

  @override
  Future<void> setProperty(String clave, String valor) async {}
  @override
  Future<String?> getProperty(String clave) async => null;
  @override
  Future<void> command(List<String> orden) async {}

  String get idActual => _id;
}

class _EstadoYouTube implements EstadoJugador {
  @override
  Duration position = Duration.zero;
  @override
  bool playing = false;
  @override
  bool buffering = false;
}
