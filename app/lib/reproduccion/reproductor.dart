import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:media_kit_video/media_kit_video.dart';

import '../nucleo/ajustes.dart';
import '../nucleo/ahorro.dart';
import '../nucleo/bloqueo_youtube.dart';
import '../nucleo/cache_previa.dart';
import '../nucleo/catalogo.dart';
import '../nucleo/elegir_letra.dart';
import '../nucleo/musica_libre.dart';
import '../nucleo/coleccion.dart';
import '../nucleo/eq_avanzado.dart';
import '../nucleo/mezcla_dj.dart';
import '../nucleo/premium_letras.dart';
import '../nucleo/recomendador.dart';
import '../nucleo/ritmo.dart';
import '../nucleo/red.dart';
import '../nucleo/set_dj.dart' as set_dj;
import '../nucleo/sonoridad.dart';
import '../nucleo/cotejo_audio.dart';
import '../nucleo/letras_cache.dart';
import '../nucleo/streams.dart';
import '../nucleo/transiciones.dart';
import '../nucleo/analizador_ritmo.dart';
import '../nucleo/transicion_dj.dart';
import '../nucleo/version.dart' show versionApp;
import '../nucleo/vida_app.dart';
import 'audifonos_control.dart' show conAudifonos;
import 'cola_ops.dart' as cola;
import 'dj_en_vivo.dart';
import 'frenos.dart';
import 'guarda_recargas.dart';
import 'jugador_exo.dart';
import 'motor_eleccion.dart';
import 'vigia_proceso.dart';
import 'jugador.dart';
import 'pausa_suave.dart';
import 'retomar.dart';
import 'cast.dart';
import 'salida_audio.dart';
import 'sesion_ios.dart';
import 'salida_unica.dart';
import 'sesion_medios.dart';
import 'sin_internet.dart';
import '../nucleo/duracion_segura.dart';

const frecuenciasEq = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000];
const presetsEq = <String, List<int>>{
  'Plano': [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
  'Graves potentes': [6, 5, 4, 2, 0, 0, 0, 0, 0, 0],
  'Agudos claros': [0, 0, 0, 0, 0, 1, 2, 4, 5, 6],
  'Voces': [-2, -1, 0, 2, 4, 4, 3, 1, 0, -1],
  'Pop': [-1, 1, 3, 4, 2, 0, -1, -1, 1, 2],
  'Rock': [4, 3, 2, 0, -1, -1, 1, 3, 4, 4],
  'Electrónica': [5, 4, 1, 0, -2, 1, 0, 2, 4, 5],
  'Reguetón': [6, 5, 3, 1, 0, -1, 0, 2, 3, 3],
  'Hip hop': [5, 4, 2, 3, -1, -1, 1, 0, 2, 3],
  'Clásica': [3, 2, 1, 0, 0, 0, -1, -1, 1, 2],
  'Jazz': [3, 2, 1, 2, -1, -1, 0, 1, 2, 3],
  'Acústica': [3, 2, 1, 1, 2, 2, 3, 3, 2, 1],
  'Noche (suave)': [-3, -2, -1, 0, 1, 1, 0, -1, -2, -3],
  'Altavoz pequeño': [-6, -4, 0, 3, 4, 3, 2, 1, 0, -2],
};
const _nombresSalto = {
  'music_offtopic': 'parte sin música', 'sponsor': 'patrocinio', 'selfpromo': 'autopromoción',
  'interaction': 'recordatorio de suscripción',
};

/// El libmpv de iPhone (media_kit_libs_ios_video 1.1.4 = libmpv-darwin-build
/// v0.6.0, mpv 0.36) trae un ffmpeg minimo: de los filtros de sonido solo
/// `equalizer` y `aresample` (ni `volume`, ni `loudnorm`, ni `alimiter`), y su
/// salida `audiounit` desactiva la AVAudioSession al cerrarse.
bool get _ios => defaultTargetPlatform == TargetPlatform.iOS;

/// El libmpv de Android (media_kit_libs_android_*) trae el mismo ffmpeg minimo:
/// de los filtros de sonido solo `equalizer`, `aresample` y `scaletempo`.
/// Pedirle `loudnorm`, `alimiter`, `volume` o `astats` no da error al ponerlo:
/// falla al abrir la cancion, mpv apaga el sonido ("Audio filter initialized
/// failed") y la cancion no suena. Asi fallaban todas en la 2.0.0-2.0.5, porque
/// "normalizar" viene encendido. En los dos telefonos el sonido va como en iPhone.
bool get _filtrosMinimos =>
    defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.android;

enum EstadoRepro { parado, cargando, sonando, pausa }

/// Uno de los dos motores (libmpv en el teléfono y la PC; el reproductor de
/// YouTube en la web, ver [Jugador]) con su pantalla de video.
class _Motor implements SalidaMotor {
  _Motor() {
    // lo que dice el motor por dentro (403, certificados, red...) al registro del sistema
    subs.add(player.stream.log.listen((l) {
      if (l.level == 'error' || l.level == 'fatal' || l.level == 'warn') {
        debugPrint('mpvlog ${l.prefix}: ${l.text.trim()}');
      }
    }));
    // el de respaldo (ExoPlayer) no tiene propiedades de mpv ni limitador por sesión
    _listo = respaldo ? Future<void>.value() : _afinar().catchError((_) {});
    if (_mpvAndroid) _vivos.add(this);
  }

  final Jugador player = Jugador.crear();

  /// Las opciones de mpv puestas (la salida de sonido se elige después de esto).
  late final Future<void> _listo;

  /// ¿Es un mpv de Android? (los únicos con salida AudioTrack, ver salida_unica.dart)
  bool get _mpvAndroid => !kIsWeb && !respaldo && defaultTargetPlatform == TargetPlatform.android;

  /// Los mpv de Android que aún no se cerraron del todo (también los que se están cambiando).
  static final Set<_Motor> _vivos = {};

  /// La sesión de audio con limitador reservada para este motor (null: no hay).
  int? _sesionPropia;

  /// ¿Tiene puesto `ao=audiotrack`? Si no, suena por opensles (sin JNI).
  bool _audiotrack = false;

  @override
  bool get tieneSonido => fuente != null;

  @override
  bool get pideAudiotrack => _audiotrack;

  @override
  Future<String?> salidaAbierta() async {
    final ao = await player.getProperty('current-ao').timeout(const Duration(seconds: 1));
    return ao ?? '';
  }

  /// ¿Tiene este motor un limitador del sistema para cuando suene por audiotrack?
  bool get conLimitador => _sesionPropia != null;

  /// Antes de abrir una canción: audiotrack (con su limitador) solo si ningún otro mpv la tiene
  /// abierta; si no, opensles. Nunca lanza.
  Future<void> prepararSalida() async {
    if (!_mpvAndroid) return;
    await _listo;
    if (_sesionPropia == null || _cerrado) return; // sin sesión suena siempre por opensles
    bool libre;
    try {
      libre = await puedeUsarAudiotrack(this, _vivos.toList());
    } catch (_) {
      libre = false;
    }
    if (libre == _audiotrack) return;
    // a opensles se pasa SIEMPRE antes de que suene junto a otro; si mpv no acepta el cambio,
    // _audiotrack se queda como estaba y el otro motor lo verá
    try {
      await player.setProperty('ao', libre ? 'audiotrack,opensles' : 'opensles');
      _audiotrack = libre;
      debugPrint('Caudal: salida de sonido ${libre ? 'audiotrack' : 'opensles (suena otro motor)'}');
    } catch (_) {}
  }

  /// ¿Es el motor de respaldo de Android (ExoPlayer)? Sin filtros ni video.
  bool get respaldo => player is JugadorExo;

  /// Lo que escucha el reproductor de este motor: se cancela al cerrarlo.
  final List<StreamSubscription<dynamic>> subs = [];

  bool _cerrado = false;

  /// Lo apaga del todo (motor, escuchas y el efecto de su sesión de audio). Para cambiarlo por
  /// uno nuevo (vigia_proceso.dart); nunca lanza.
  Future<void> cerrar() async {
    if (_cerrado) return;
    _cerrado = true;
    for (final s in subs) {
      try {
        await s.cancel();
      } catch (_) {}
    }
    subs.clear();
    fuente = null;
    try {
      await player.stop().timeout(const Duration(seconds: 3));
    } catch (_) {}
    // sigue contando como «puede tener AudioTrack» hasta que mpv termina de cerrarse de verdad
    final fin = player.dispose().then<void>((_) {}, onError: (_) {});
    unawaited(fin.whenComplete(() => _vivos.remove(this)));
    try {
      await fin.timeout(const Duration(seconds: 5));
    } catch (_) {}
    final s = _sesionPropia;
    _sesionPropia = null;
    if (s != null) await SalidaAudio.soltar(s);
  }

  /// La pantalla del video de mpv: se crea la primera vez que hace falta (no al
  /// abrir la app). En la web es null: el video es el recuadro de YouTube.
  VideoController? get video {
    final v = player.video;
    if (v != null) conPantalla = true;
    return v;
  }

  /// ¿Se le creó ya la pantalla de video? (ocupa memoria aunque no se vea: ver
  /// [Reproductor._cambiarMotorLibre])
  bool conPantalla = false;

  /// Lectura anticipada generosa: que un bajon de red no corte nada.
  Future<void> _afinar() async {
    final opciones = {
      'cache': 'yes',
      // la caché va en memoria: en Android mpv no tiene carpeta para la de disco y en cada canción
      // intentaba crearla, fallaba («mkv: Failed to create file cache») y volvía a la memoria
      'cache-on-disk': 'no',
      'cache-secs': '60',
      'demuxer-readahead-secs': '30',
      // demuxer-max-bytes va segun lo que se abra (ver [_ajustarLectura])
      // lo ya oído que se guarda para retroceder: en el teléfono basta con menos (dos motores = el doble)
      'demuxer-max-back-bytes': _filtrosMinimos ? '6MiB' : '16MiB',
      'cache-pause-initial': 'no',
      'cache-pause-wait': '1',
      // Sin `stream-lavf-o reconnect…` ni `network-timeout` (los trajo la 2.7.5): con ellos ffmpeg
      // reabría la conexión por su cuenta, a espaldas del reproductor, y en la 2.7.5 hubo cierres
      // nativos del motor (Honor, Android 14: «Scudo… NO MEMORY» en CodecLooper). Las caídas de red
      // las resuelve el reproductor, con tope (ver guarda_recargas.dart).
      'ytdl': 'no',
      'audio-buffer': '0.3',
      // donde no hay limitador (iPhone) la subida de Volumen maximo va por el volumen de mpv
      if (_filtrosMinimos) 'volume-max': '200',
    };
    for (final e in opciones.entries) {
      try {
        await player.setProperty(e.key, e.value);
      } catch (_) {}
    }
    // Android: este motor suena en su propia sesion de audio, que lleva el limitador del
    // sistema (Sonido.kt). Hace falta la salida audiotrack de mpv (media_kit pone opensles).
    // La salida (audiotrack u opensles) NO se pone aquí: la elige [prepararSalida] antes de cada
    // canción, para que nunca haya dos AudioTrack de mpv a la vez (salida_unica.dart).
    final s = await SalidaAudio.nuevaSesion();
    if (s != null) {
      try {
        await player.setProperty('audiotrack-session-id', '$s');
        _sesionPropia = s;
      } catch (_) {
        await SalidaAudio.soltar(s);
      }
    }
  }

  /// Sesion de audio de Android con limitador que suena AHORA (null: no hay, p. ej. en iPhone, o
  /// este motor va por opensles porque suena otro).
  int? get sesion => _audiotrack ? _sesionPropia : null;

  /// dB que lleva la cancion de este motor (Volumen maximo + preamplificador + margen del EQ).
  double gananciaDb = 0;

  /// Lo que se multiplica al volumen de mpv cuando la ganancia no la pone el sistema.
  double factorMpv = 1;

  /// El volumen de la app por la ganancia de la cancion que suena en este motor.
  Future<void> fijarVolumen(double v) => player.setVolume(v * factorMpv);

  Fuente? fuente;

  /// Lo que se lee por adelantado segun lo que suena: con solo audio, 16 MiB
  /// son ya varios minutos de cancion; con video hacen falta los 64 MiB.
  bool? _lecturaVideo;

  Future<void> _ajustarLectura(bool video) async {
    if (_lecturaVideo == video) return;
    _lecturaVideo = video;
    try {
      await player.setProperty('demuxer-max-bytes', video ? (_filtrosMinimos ? '40MiB' : '64MiB') : '16MiB');
    } catch (_) {}
  }

  Future<void> abrir(Fuente f, {Duration inicio = Duration.zero, bool pausado = false,
      double volumen = 100, double velocidad = 1, bool video = true}) async {
    fuente = f;
    await _ajustarLectura(video || f.alto > 0 || f.audioUrl != null);
    // En modo audio mpv no decodifica imagen: sin esto, un archivo descargado con video (o un
    // enlace que lo traiga) levantaba el decodificador de video del teléfono para nadie.
    try {
      await player.setProperty('vid', video ? 'auto' : 'no');
    } catch (_) {}
    await player.setVolume(volumen * factorMpv);
    await player.setRate(velocidad);
    await player.open(f, inicio: inicio > const Duration(seconds: 1) ? inicio : null, play: !pausado);
  }

  /// Devuelve si tenia algo cargado (en iPhone, cerrar su salida de sonido
  /// apaga la sesion de audio de toda la app).
  Future<bool> detener() async {
    final tenia = fuente != null;
    fuente = null;
    try {
      await player.stop();
    } catch (_) {}
    return tenia;
  }
}

/// El reproductor de Caudal: la cola como Spotify y el motor como el escritorio.
class Reproductor extends ChangeNotifier {
  Reproductor(this.ajustes, this.coleccion, this.streams) {
    _a = _nuevoMotor();
    _b = _nuevoMotor();
    _iniciarVigia();
    // la letra se elige por la duración del audio que suena, no por la anunciada
    LetrasCache.i
      ..vincular(coleccion)
      ..duracionReal = ((clave) => '${actual?['clave']}' == clave ? duracion.value : null)
      ..cotejador = kIsWeb ? null : _cotejarLetra;
    volumen = ajustes.entero('volumen').toDouble();
    velocidad = ajustes.decimal('velocidad');
    aleatorio = ajustes.sino('aleatorio');
    repetir = ajustes.texto('repetir');
    cast; // arranca Google Cast ya (y retoma una sesión con la tele que quedó abierta)
    // lo fuerte que suena cada video ya visto, para cuando vuelva (tambien desde el disco)
    RegistroSonoridad.i = RegistroSonoridad(
      leer: () => coleccion.estado('sonoridad'),
      escribir: (m) => coleccion.guardarEstado('sonoridad', m),
    );
    unawaited(RegistroSonoridad.i.cargar().catchError((_) {}));
    // el ajuste del ecualizador avanzado de cada salida entra solo al cambiar de salida
    unawaited(SalidaAudio.escuchar(_alCambiarSalida).catchError((_) {}));
    // DJ en vivo: cada cambio de la cola vuelve a planear el próximo cambio y lo que hay que analizar
    addListener(_alCambiarColaDj);
    if (!Jugador.esWeb) {
      // lo ya analizado primero: si no, el DJ en vivo volvería a escuchar canciones que ya conoce
      unawaited(_analizadorDj.cargar().then((_) {
        if (djEnVivo) djVivo.encender(true);
        _alCambiarColaDj();
      }));
    }
    aplicarSonido();
    // al apagar la descarga previa se borra lo adelantado
    _previaActiva = ajustes.sino('cache_previa');
    ajustes.addListener(_alCambiarAjustes);
    // al salir de la app: la sesión se guarda ya y lo que no se ve se suelta
    VidaApp.primerPlano.addListener(_alCambiarPrimerPlano);
  }

  final Ajustes ajustes;
  final Coleccion coleccion;
  final Streams streams;
  late _Motor _a;
  late _Motor _b;

  /// Un motor con todo lo que el reproductor escucha de él (se suelta al cerrarlo).
  _Motor _nuevoMotor() {
    final m = _Motor();
    m.subs.addAll([
      m.player.stream.position.listen((p) => _alPosicion(m, p)),
      m.player.stream.duration.listen((d) => _alDuracion(m, d)),
      m.player.stream.playing.listen((s) => _alSonar(m, s)),
      m.player.stream.buffering.listen((b) => _alEsperar(m, b)),
      m.player.stream.completed.listen((c) {
        if (c) _alTerminar(m);
      }),
      m.player.stream.error.listen((e) => _alError(m, e)),
    ]);
    return m;
  }

  /// ¿Suena con el motor de respaldo de Android? (sin ecualizador, filtros ni video)
  bool get motorRespaldo => _a.respaldo;

  bool _renovando = false;

  /// Cambia los dos motores por unos nuevos y sigue la canción donde iba. Lo pide el vigía del
  /// proceso cuando mpv se come la memoria, o al pasar al motor de Android. Nunca lanza.
  Future<void> renovarMotores(String por) async {
    if (_renovando || kIsWeb) return;
    _renovando = true;
    try {
      debugPrint('Caudal: motores nuevos ($por)');
      final pista = actual;
      final donde = posicion.value;
      final seguia = estado == EstadoRepro.sonando || estado == EstadoRepro.cargando;
      _suave.cancelar();
      _cortarFundido();
      _traspaso = null;
      _atasco?.cancel();
      _atasco = null;
      _gen++;
      _armado = null; // el motor armado se cierra con los viejos
      _olvidarDj();
      final viejos = [_a, _b];
      _a = _nuevoMotor();
      _b = _nuevoMotor();
      _usaA = true;
      _eq3.clear();
      _midiendo.clear();
      // el de respaldo no tiene imagen: se sigue oyendo lo que se veía
      if (_a.respaldo && modo == 'video') modo = 'audio';
      notifyListeners();
      for (final v in viejos) {
        await v.cerrar();
      }
      await aplicarSonido();
      if (pista != null && identical(pista, actual)) {
        await _cargar(pista, inicio: donde, mismo: true, pausado: !seguia, intento: 1);
      }
    } catch (e) {
      debugPrint('Caudal: no se pudieron renovar los motores ($e)');
    } finally {
      _renovando = false;
    }
  }

  // ------------------------------------------------------------ descarga previa, ahorro y segundo plano

  /// Las próximas de la cola, bajadas con wifi a una caché con tope (nucleo/cache_previa.dart).
  /// Suenan desde el teléfono como las descargadas, pero no entran en «Descargados».
  late final CachePrevia cachePrevia = CachePrevia(
    motor: streams.motor,
    activa: () => !kIsWeb && ajustes.sino('cache_previa'),
    topeMb: () => ajustes.entero('cache_previa_mb'),
    calidad: () => ajustes.texto('calidad_audio'),
  );

  bool _previaActiva = true;

  void _alCambiarAjustes() {
    final activa = ajustes.sino('cache_previa');
    if (activa == _previaActiva) return;
    _previaActiva = activa;
    if (!activa && !kIsWeb) unawaited(cachePrevia.vaciar());
  }

  /// La calidad del sonido por internet: con datos la de datos y, con el ahorro puesto, la más ligera.
  String get _calidadAudio => calidadAudioPara(
      conDatos: Red.conDatos, ahorro: Ahorro.i.activo,
      wifi: ajustes.texto('calidad_audio'), datos: ajustes.texto('calidad_audio_datos'));

  /// La copia adelantada con wifi de [p] (solo sonido), o null. [usar]: se va a abrir ya.
  String? _copiaPrevia(Json p, {bool usar = false}) {
    if (kIsWeb) return null;
    final vid = '${p['video_id'] ?? ''}';
    return vid.isEmpty ? null : cachePrevia.ruta(vid, usar: usar);
  }

  /// ¿Suena ahora una copia adelantada? (no cuenta como canción del teléfono)
  bool get _suenaPrevia => fuente?.previa == true;

  /// Pide que se adelanten las próximas de la cola (solo baja con wifi; ver cache_previa.dart).
  void _pedirPrevias() {
    if (kIsWeb || !ajustes.sino('cache_previa') || repetir == 'una') return;
    final vids = <String>[];
    for (final p in [...proximas, ...secuencia.skip(pos + 1)]) {
      if (vids.length >= cuantasPrevias) break;
      final vid = '${p['video_id'] ?? ''}';
      if (vid.isEmpty || coleccion.estaDescargada(p) || coleccion.copiaLocal(vid) != null) continue;
      vids.add(vid);
    }
    if (vids.isEmpty) return;
    cachePrevia.pedir(vids, sonando: '${actual?['video_id'] ?? ''}');
  }

  void _alCambiarPrimerPlano() {
    if (VidaApp.primerPlano.value) return;
    // si Android cierra Caudal en segundo plano, al volver se retoma justo aquí
    if (actual != null) unawaited(guardarSesion().catchError((_) {}));
    _cambiarMotorLibre();
  }

  /// En segundo plano y sin video, el motor libre que tenga pantalla de video se cambia por uno nuevo:
  /// la pantalla (su superficie y su contexto gráfico) ocupa memoria aunque no se vea. Solo el motor
  /// que no suena ni espera para entrar: nunca corta nada.
  void _cambiarMotorLibre() {
    if (kIsWeb || VidaApp.primerPlano.value || modo == 'video' || _renovando) return;
    final libre = _otro;
    if (!libre.conPantalla || libre.fuente != null) return;
    if (_fundido != null || _traspaso != null || _armado != null || _armando) return;
    final nuevo = _nuevoMotor();
    if (identical(libre, _a)) {
      _a = nuevo;
    } else {
      _b = nuevo;
    }
    for (final mapa in [_eq3, _filtroDj, _envioDj, _cadenaDjPuesta, _marcaPos, _tasaDj]) {
      mapa.remove(libre);
    }
    _estiradoDj.remove(libre);
    _midiendo.remove(libre);
    debugPrint('Caudal: motor libre renovado (soltó su pantalla de video en segundo plano)');
    unawaited(libre.cerrar().then((_) => aplicarSonido()).catchError((_) {}));
  }

  // ------------------------------------------------------------ vigía del proceso

  static const _canalSalidas = MethodChannel('caudal/salidas');
  final VigiaProceso _vigia = VigiaProceso();
  Timer? _relojVigia;
  bool _mirando = false;

  /// Tras pasar al de respaldo, si aun así crece, el problema no es el motor: no se insiste.
  bool _vigiaRendido = false;

  void _iniciarVigia() {
    if (!EleccionMotor.hayRespaldo) return; // Android e iPhone
    _relojVigia = Timer.periodic(const Duration(seconds: 20), (_) => unawaited(_mirarProceso()));
  }

  Future<void> _mirarProceso() async {
    if (_mirando || _vigiaRendido || _renovando) return;
    if (estado != EstadoRepro.sonando && estado != EstadoRepro.cargando) return;
    _mirando = true;
    try {
      final v = await _canalSalidas.invokeMethod<Object?>('proceso').timeout(const Duration(seconds: 5));
      final m = MuestraProceso.de(v);
      if (m == null) return;
      final (accion, por) = _vigia.mirar(m);
      if (accion == AccionVigia.nada) return;
      debugPrint('Caudal: vigía → ${accion.name} ($por; $m)');
      final automatico = ajustes.texto(EleccionMotor.claveAjuste) != 'caudal';
      if (accion == AccionVigia.respaldo && !motorRespaldo && automatico) {
        await EleccionMotor.pasarARespaldo(version: versionApp, por: 'El motor de Caudal gastaba demasiada memoria');
        _aviso('El motor de sonido se estaba atascando: sigue con ${EleccionMotor.nombreRespaldo}, sin cortar la música.');
        await renovarMotores('respaldo: $por');
      } else if (accion == AccionVigia.respaldo) {
        // ya con el de respaldo (o elegido a mano el de Caudal): renovar de nuevo no arregla nada
        _vigiaRendido = true;
      } else {
        await renovarMotores(por);
      }
    } catch (_) {
    } finally {
      _mirando = false;
    }
  }

  _Motor get _activo => _usaA ? _a : _b;
  _Motor get _otro => _usaA ? _b : _a;
  bool _usaA = true;

  /// La pantalla del video que suena (la que pinta la vista de video).
  VideoController? get pantalla => _activo.video;

  // estado publico
  Json? actual;
  List<Json> secuencia = [];
  List<Json> original = [];
  int pos = -1;
  List<Json> proximas = [];
  Json? contexto;
  bool aleatorio = false;
  String repetir = 'no';
  String modo = 'audio'; // audio | video
  EstadoRepro estado = EstadoRepro.parado;
  double volumen = 100;
  double velocidad = 1;
  Fuente? fuente;

  /// Posicion y duracion van aparte para no repintar toda la app cada segundo.
  final ValueNotifier<Duration> posicion = ValueNotifier(Duration.zero);
  final ValueNotifier<Duration> duracion = ValueNotifier(Duration.zero);
  final _avisos = StreamController<String>.broadcast();
  Stream<String> get avisos => _avisos.stream;

  int _gen = 0;
  List<(double, double, String)> _segmentos = [];
  bool _escuchaContada = false;
  bool _buscandoRadio = false;
  Map<String, dynamic>? _fundido;
  Map<String, dynamic>? _traspaso;
  Timer? _pasosFundido;
  double _estCarga = 1.5;
  String? _calidadForzada;
  DateTime? _apagarEn;
  bool _apagarAlFinal = false;
  Timer? _relojApagado;
  DateTime _ultimoGuardado = DateTime(2000);

  /// Lo que queda del volumen mientras el temporizador para dormir lo baja.
  double _factorDormir = 1;

  // transiciones DJ
  /// Tramos "sin musica" de lo que suena (para saber donde acaba de verdad).
  List<Tramo> _tramosDj = [];
  /// Los de la siguiente, pedidos por adelantado: (video_id, tramos).
  (String, List<Tramo>)? _tramosSiguiente;
  /// Si este telefono acepto el filtro que mide el nivel (`astats`).
  bool _filtroNivel = true;

  /// Se enciende si un filtro de sonido no existe en este telefono (ver [_alError]):
  /// desde ahi suena sin filtros en vez de no sonar.
  bool _sinFiltros = false;

  /// «Bajar la voz» del modo karaoke: baja unos 20 dB lo que suena igual en los dos lados del
  /// estéreo (donde suele ir la voz) con el filtro `stereotools` de mpv. No es un separador de
  /// voz: también atenúa un poco bombo y bajo. No va en iPhone (sin filtros) ni en la web.
  bool bajarVoz = false;
  // La libmpv del móvil solo trae equalizer, aresample y scaletempo (comprobado): sin `stereotools`
  // pedirlo tumbaría TODOS los filtros de la sesión (ecualizador incluido). Queda apagado hasta
  // que el motor lo traiga; la pantalla de karaoke ya esconde el botón cuando esto es false.
  bool get puedeBajarVoz => false;

  Future<void> ponerBajarVoz(bool v) async {
    if (v == bajarVoz) return;
    bajarVoz = v;
    if (puedeBajarVoz) await aplicarSonido();
  }

  /// Voz y tono del escenario de karaoke (nucleo/karaoke_audio.dart): van por el trozo del ensayo
  /// ([afEnsayo]) con lo que sí trae la libmpv de Android (`format`, `aresample`, `equalizer`,
  /// `scaletempo`). Solo Android con mpv; en iPhone, la web y ExoPlayer no se ofrece.
  bool get puedeSonidoKaraoke =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android && ensayoConFiltros && !vozKaraokeFallo;

  /// Este teléfono no aceptó los filtros del karaoke: no se vuelven a pedir en esta sesión.
  bool vozKaraokeFallo = false;
  bool _karaokeSonando = false;

  /// La velocidad de antes de cambiar el tono (con tono, la velocidad de mpv es la del tono).
  double _velocidadSinKaraoke = 1;

  /// Pone la voz y el tono del karaoke ([af] y [tasa] de `sonidoKaraokeTelefono`); con [af] vacío y la
  /// tasa de antes, todo vuelve a como estaba. Nunca lanza.
  Future<void> fijarKaraoke({String af = '', double? tasa, bool sinCorreccionTono = false}) async {
    if (af.isNotEmpty && !puedeSonidoKaraoke) return;
    if (af.isNotEmpty && !_karaokeSonando) _velocidadSinKaraoke = velocidad;
    _karaokeSonando = af.isNotEmpty;
    try {
      if (tasa != null && tasa != velocidad) await fijarVelocidad(tasa, guardar: false);
      await fijarEnsayo(af: af, sinCorreccionTono: sinCorreccionTono);
    } catch (_) {}
    if (af.isEmpty || _activo.fuente == null) return;
    // mpv no acepta una cadena que no puede montar y se queda con la de antes (aplicarSonido lo calla):
    // se mira si quedó puesta; si no, este teléfono no puede y la canción sigue como estaba
    String? puesto;
    try {
      puesto = await _activo.player.getProperty('af').timeout(const Duration(seconds: 1));
    } catch (_) {}
    final esperado = af.contains('out-channels') ? 'out-channels' : 'speed=pitch';
    if (puesto != null && !puesto.contains(esperado)) {
      _karaokeSonando = false;
      vozKaraokeFallo = true;
      try {
        await fijarEnsayo();
        await fijarVelocidad(_velocidadSinKaraoke, guardar: false);
      } catch (_) {}
      _aviso('Este teléfono no puede cambiar la voz ni el tono; la canción sigue normal.');
      notifyListeners();
    }
  }

  final _silencioFinal = DetectorSilencio();
  final _silencioEntrada = DetectorSilencio(umbralDb: -50, minimo: const Duration(milliseconds: 300));
  final Set<_Motor> _midiendo = {};

  bool get _dj => ajustes.sino('transicion_dj') && !modoEstudio;

  /// «Mezcla DJ»: enlaza las canciones con un cambio largo y de graves.
  bool get _mezclaDj => ajustes.sino('mezcla_dj') && !modoEstudio;

  /// Los pasos del set de la mesa del Mezclador que suena ahora: cada pista
  /// de [secuencia] (por identidad) con como se pasa de ella a la siguiente.
  final Map<Json, PasoMezcla> _pasosSet = HashMap<Json, PasoMezcla>.identity();
  bool _cargandoSet = false;

  /// El ritmo de cada cancion del set (por clave), si se analizo.
  Map<String, AnalisisRitmo> _ritmoSet = {};

  /// El ecualizador de 3 bandas que lleva cada motor (de la cancion que suena en el).
  final Map<_Motor, String> _eq3 = {};

  /// ¿Se puede acercar el tempo de una cancion al de otra sin cambiarle el tono?
  /// Hace falta el filtro de estiramiento de tiempo del motor: en Android esta
  /// (scaletempo); en iPhone no, y alli se mezcla sin igualar el tempo.
  bool get puedeEstirarTiempo => !_ios && !kIsWeb;

  /// ¿Se pueden hacer los barridos de filtro y el cambio de graves?
  bool get puedeFiltrar => !Jugador.esWeb && !_sinFiltros;

  /// El eco necesita un filtro que el motor del telefono no trae.
  bool get puedeEco => false;

  /// Una prueba de un paso: al terminar el cambio se pausa sola.
  bool _probando = false;
  String _resolviendoSiguiente = '';

  /// ¿Suena ahora un set de la mesa del Mezclador?
  bool get sonandoSet => actual != null && _pasosSet.containsKey(actual);

  // ------------------------------------------------------------ sonido

  /// ¿Falta un limitador de verdad? (iPhone, o un Android sin efectos del sistema): ahí
  /// «Volumen máximo» sube poco para no recortar. En la PC y en Android 7+ lo hay.
  bool get sonidoLimitado => _filtrosMinimos && !_a.conLimitador && !_b.conLimitador;

  /// ¿Suena el ecualizador avanzado? (solo con beneficios de donador)
  bool get eqAvanzadoActivo => ajustes.sino('eq_avanzado') && esPremiumLetras();

  /// (dB antes del ecualizador, filtros del ecualizador) del ecualizador que suena.
  /// (dB antes del ecualizador, filtros) del ecualizador que suena, con la corrección de
  /// «Perfil de tus audífonos» delante (reproduccion/audifonos_control.dart).
  (double, List<String>) _ecualizador() => conAudifonos(_ecualizadorPropio());

  (double, List<String>) _ecualizadorPropio() {
    if (eqAvanzadoActivo) {
      final e = ajustes.eqAvanzado;
      return (gananciaPrevia(e.bandas, e.preamp), partesFiltroAvanzado(e.bandas));
    }
    if (!ajustes.sino('ecualizador')) return (0.0, const <String>[]);
    final bandas = ajustes.bandasEq;
    final partes = <String>[
      for (var i = 0; i < min(10, bandas.length); i++)
        if (bandas[i] != 0) 'equalizer=f=${frecuenciasEq[i]}:t=o:w=1:g=${bandas[i]}',
    ];
    final maximo = bandas.take(10).fold<int>(0, max);
    // margen para que al subir bandas no sature
    return (maximo > 0 ? -maximo * 0.6 : 0.0, partes);
  }

  /// dB que lleva una cancion: el margen o preamplificador del ecualizador y la ganancia de
  /// «Volumen maximo» segun su sonoridad. [conLimitador]: si detras hay un limitador.
  double gananciaPara(Fuente f, {bool conLimitador = true}) {
    final previa = _ecualizador().$1;
    final nivel = ajustes.nivelVolumen;
    final lufs = f.lufs ?? RegistroSonoridad.i.lufs(f.videoId);
    final g = gananciaDb(nivel, lufs: lufs, extra: previa, conLimitador: conLimitador);
    return ((previa + g) * 100).roundToDouble() / 100;
  }

  /// Le pone a un motor la ganancia de la cancion que va a sonar en el (antes de abrirla).
  Future<void> _prepararGanancia(_Motor m, Fuente f) async {
    if (kIsWeb) {
      // YouTube pone su volumen; al audio del navegador solo le llega el ecualizador
      if (!f.esYouTubeWeb) await _ponerAf(m, '');
      return;
    }
    if (!_filtrosMinimos) {
      // PC: ganancia y limitador van en la cadena de filtros de ese motor
      m.gananciaDb = gananciaPara(f);
      m.factorMpv = 1;
      await _ponerAf(m, '');
      return;
    }
    final s = m.sesion;
    if (s != null) {
      final total = gananciaPara(f);
      final quien = await SalidaAudio.ganancia(s, total);
      if (quien == 'dp') {
        m.gananciaDb = total;
        m.factorMpv = 1;
        return;
      }
      if (quien == 'realce') {
        m.gananciaDb = total;
        m.factorMpv = factorVolumenMpv(min(0.0, total));
        return;
      }
    }
    // sin limitador (iPhone): por el volumen de mpv y subiendo poco
    final total = gananciaPara(f, conLimitador: false);
    m.gananciaDb = total;
    m.factorMpv = factorVolumenMpv(total);
  }

  /// Al cambiar la salida (audifonos, parlante, bluetooth): su ajuste del ecualizador avanzado.
  Future<void> _alCambiarSalida(String? antes, String ahora) async {
    final e = ajustes.eqAvanzado;
    final puesto = e.alCambiarSalida(premium: esPremiumLetras(), antes: antes, ahora: ahora);
    if (puesto == null) return;
    await ajustes.ponerEqAvanzado(e);
    await aplicarSonido();
    _aviso('Suena por ${(nombresSalida[ahora] ?? ahora).toLowerCase()}: ecualizador «$puesto»');
  }

  /// Multiplicador del volumen que ya no hace falta: la ganancia va por motor ([_Motor.factorMpv]).
  double get _factorSalida => 1;

  /// Volumen que se le da al motor (el de la app por el factor de iPhone).
  double get _salida => volumen * _factorSalida * _factorDormir * _factorEstudio * _suave.factor;

  /// Play y pausa suaves (ver pausa_suave.dart): su factor multiplica el
  /// volumen sin tocar el que guardo el usuario.
  late final PausaSuave _suave = PausaSuave(
    aplicar: () async {
      if (_fundido == null && _traspaso == null && _activo.fuente != null) {
        await _activo.fijarVolumen(_salida);
      }
    },
    pausarMotor: () => _activo.player.pause(),
    reanudarMotor: () => _activo.player.play(),
  );

  /// Enviar a Chromecast / altavoces con Google Cast (ver cast.dart).
  late final ControlCast cast = ControlCast(AnfitrionCast(
    pista: () => actual, fuente: () => fuente, posicion: posicion, duracion: duracion,
    sonandoLocal: () => estado == EstadoRepro.sonando || estado == EstadoRepro.cargando,
    fijarEstado: (e) => _fijarEstado(EstadoRepro.values.byName(e)),
    callarLocal: () async { _suave.cancelar(); _traspaso = null; _cortarFundido(); await _a.detener(); await _b.detener(); },
    volverLocal: (p, sonar) async { _fijarEstado(EstadoRepro.parado); posicion.value = p; if (sonar && actual != null) await _cargar(actual!, inicio: p, mismo: true); },
    siguiente: () async { if (_apagarAlFinal) { _apagarAlFinal = false; return detener(); } await siguiente(automatico: true); },
    aviso: _aviso));

  /// Donde ibas en las canciones largas (sets, mixes).
  late final MemoriaRetomar _retomar = MemoriaRetomar(
    leer: () => coleccion.estado('retomar'),
    escribir: (m) => coleccion.guardarEstado('retomar', m),
  );
  DateTime _ultimoRetomar = DateTime(2000);

  String _claveRetomar(Json p) => '${p['clave'] ?? p['video_id'] ?? ''}';

  /// Guarda por donde vas si la cancion es larga (cada 15 s, al pausar y al cerrar).
  Future<void> _guardarRetomar() async {
    _ultimoRetomar = DateTime.now();
    final a = actual;
    if (a == null || _traspaso != null || _fundido != null || estado == EstadoRepro.cargando) return;
    final dur = duracion.value;
    if (!pideRetomar(dur)) return;
    try {
      await _retomar.guardar(_claveRetomar(a), posicion.value, dur);
    } catch (_) {}
  }

  /// «Desde el inicio» del aviso de retomar: vuelve al principio y lo olvida.
  Future<void> desdeElInicio() async {
    final a = actual;
    if (a != null) unawaited(_retomar.olvidar(_claveRetomar(a)).catchError((_) {}));
    await buscar(Duration.zero);
  }

  /// En iPhone el VP9 no tiene decodificador por hardware y el AV1 de este
  /// libmpv tampoco: H.264 (videotoolbox) gasta mucho menos bateria.
  String get _codecVideo {
    final c = ajustes.texto('codec_video');
    return _ios && (c == 'auto' || c == 'sin_av1') ? 'compatible' : c;
  }

  /// Los filtros de un motor. En el telefono el libmpv solo trae `equalizer`: el ecualizador
  /// (normal o avanzado) y nada mas; la ganancia va por el sistema o por el volumen. En la PC:
  /// ganancia fija de la cancion ([ganancia]) + ecualizador + limitador de picos verdaderos.
  String cadenaFiltros({double ganancia = 0}) {
    if (_sinFiltros) return '';
    final (previa, eq) = _ecualizador();
    if (_filtrosMinimos) {
      return eq.isEmpty ? '' : 'lavfi=[${eq.join(',')}]';
    }
    final partes = <String>[...eq];
    if (bajarVoz) partes.add('stereotools=mlev=0.1');
    // sin motor (pruebas, o antes de la primera cancion) va solo el margen del ecualizador
    final total = ganancia != 0 ? ganancia : previa;
    if (ajustes.nivelVolumen != null || total > 0) {
      partes.addAll(partesGananciaYLimitador(total));
      if (total.abs() >= 0.05) {
        // la ganancia va delante del ecualizador (como un preamplificador)
        final g = partes.removeAt(eq.length + (bajarVoz ? 1 : 0));
        partes.insert(0, g);
      }
    } else if (total.abs() >= 0.05) {
      partes.insert(0, 'volume=${total.toStringAsFixed(2)}dB');
    }
    final base = partes.isEmpty ? '' : 'lavfi=[${partes.join(',')}]';
    if (!medirNivel || !_dj || !_filtroNivel) return base;
    // transiciones DJ: mide el nivel de lo que sale (no cambia el sonido) para
    // notar el silencio del final; se lee en `af-metadata/caudal`
    const medidor = '@caudal:lavfi=[astats=metadata=1:reset=1]';
    return base.isEmpty ? medidor : '$base,$medidor';
  }

  /// Solo en Android: el libmpv de iPhone no trae `astats`.
  bool get medirNivel => !_filtrosMinimos;

  // ------------------------------------------------------------ modo ensayo (ui/paginas/ensayo_pagina.dart)

  /// El trozo de filtros del modo ensayo (bajo con `equalizer`, tono con `scaletempo`): va al final de los de
  /// siempre. Vacío fuera del ensayo; nunca se pone si un filtro ya falló en este teléfono.
  String afEnsayo = '';

  String _conEnsayo(String af) => _sinFiltros ? af : sumarFiltro(af, afEnsayo);

  /// ¿Puede el ensayo cambiar el sonido en este motor? (ExoPlayer y la web no tienen filtros de mpv).
  bool get ensayoConFiltros => !kIsWeb && !_sinFiltros && !_activo.respaldo;

  /// Pone el trozo del ensayo. [sinCorreccionTono]: con el tono cambiado la velocidad de mpv es el factor del
  /// tono y su `scaletempo` propio deja paso al del ensayo (ver nucleo/ensayo.dart, tonoTelefono).
  Future<void> fijarEnsayo({String af = '', bool sinCorreccionTono = false}) async {
    afEnsayo = af;
    for (final m in [_a, _b]) {
      try {
        await m.player.setProperty('audio-pitch-correction', sinCorreccionTono ? 'no' : 'yes');
      } catch (_) {}
    }
    await aplicarSonido();
  }

  /// Una orden `af-command` a los filtros del ensayo, sin rehacer la cadena (no corta el sonido).
  Future<void> ordenEnsayo(String orden, String valor, String filtro) async {
    for (final m in [_a, _b]) {
      try {
        await m.player.command(['af-command', 'ensayo', orden, valor, filtro]);
      } catch (_) {}
    }
  }

  /// El bucle A–B de mpv (null: sin ese punto).
  Future<void> fijarBucleAB(double? a, double? b) async {
    _bucleEnsayo = a != null || b != null; // con un bucle puesto no se mezcla con la siguiente
    try {
      await _activo.player.setProperty('ab-loop-a', a == null ? 'no' : a.toStringAsFixed(3));
      await _activo.player.setProperty('ab-loop-b', b == null ? 'no' : b.toStringAsFixed(3));
    } catch (_) {}
  }

  Future<void> aplicarSonido() async {
    for (final m in [_a, _b]) {
      // la ganancia de lo que ya suena en cada motor, con los ajustes nuevos
      final f = m.fuente;
      if (f != null && _filtrosMinimos) await _prepararGanancia(m, f);
      if (f != null && !_filtrosMinimos && !kIsWeb) m.gananciaDb = gananciaPara(f);
      // (la cadena del DJ va detrás: así el ecualizador de siempre y el del ensayo no cambian de sitio)
      final dj = _afDj(m);
      var af = _conEnsayo(sumarFiltro(sumarFiltro(cadenaFiltros(ganancia: m.gananciaDb), _eq3[m] ?? ''), dj));
      try {
        await m.player.setProperty('af', af);
      } catch (_) {
        if (af.contains('@caudal:')) {
          // sin el medidor de nivel: se queda el resto y el DJ tira de SponsorBlock
          _filtroNivel = false;
          af = _conEnsayo(sumarFiltro(sumarFiltro(cadenaFiltros(ganancia: m.gananciaDb), _eq3[m] ?? ''), dj));
          try {
            await m.player.setProperty('af', af);
          } catch (_) {}
        }
        // si el filtro no esta disponible en este telefono, suena sin el
      }
      _anotarCadenaDj(m, dj);
      // durante una mezcla al compás la que entra va a la velocidad del plan (la pone su reloj)
      if (_fundido?['plan'] != null && identical(m, _fundido!['entrante'])) {
        _fundido!['tasa'] = 0.0;
      } else {
        await m.player.setRate(velocidad);
      }
    }
    if (_fundido == null && _traspaso == null && _activo.fuente != null) {
      await _activo.fijarVolumen(_salida);
    }
  }

  Future<void> fijarVolumen(double v) async {
    volumen = v.clamp(0, 100);
    if (_fundido == null && _traspaso == null) await _activo.fijarVolumen(_salida);
    notifyListeners();
  }

  // ------------------------------------------------------------ iPhone

  Timer? _revivir;

  /// Apaga un motor. En iPhone, al cerrarse su salida `audiounit` mpv
  /// desactiva la sesion de audio y eso calla tambien al otro motor. El lado
  /// nativo ignora esa orden mientras suena (sesion_ios.dart), asi que no hay
  /// hueco; solo si aun asi se apago, se le reabre la salida (ao-reload).
  Future<void> _apagar(_Motor m) async {
    final tenia = await m.detener();
    if (!_ios || !tenia || m.respaldo) return;
    _revivir?.cancel();
    _revivir = Timer(const Duration(milliseconds: 350), () async {
      final vivo = _activo;
      if (vivo.fuente == null || vivo.respaldo || !vivo.player.state.playing) return;
      if (!await SesionIOS.seApago()) return;
      vivo.player.command(['ao-reload']).catchError((_) {});
    });
  }

  /// Se pasó a audio al salir de la app: al volver, se vuelve al video.
  bool volverAVideo = false;

  /// Salir de la app o apagar la pantalla con un video sonando: pasa a modo
  /// audio sin cortar (el video se apaga al momento y lo que suena sigue
  /// mientras se prepara el audio), y al volver regresa al video en el mismo
  /// punto. Así la música no se pausa ni gasta datos y batería en una imagen
  /// que nadie ve. Con la ventanita flotante (PiP) no se llama: ahí el video
  /// se sigue viendo.
  Future<void> segundoPlano(bool fuera) async {
    if (kIsWeb) return;
    if (fuera) {
      if (volverAVideo || modo != 'video' || actual == null) return;
      if (estado != EstadoRepro.sonando && estado != EstadoRepro.cargando) return;
      volverAVideo = true;
      // sin imagen ya mismo: en segundo plano no hay donde dibujarla (iOS no deja usar la GPU)
      for (final m in [_a, _b]) {
        try {
          await m.player.setProperty('vid', 'no');
        } catch (_) {}
      }
      await cambiarModo('audio');
      return;
    }
    if (!volverAVideo) return;
    volverAVideo = false;
    for (final m in [_a, _b]) {
      try {
        await m.player.setProperty('vid', 'auto');
      } catch (_) {}
    }
    // si mientras tanto se eligió otra cosa a mano, se respeta
    if (modo == 'audio' && actual != null) await cambiarModo('video');
  }

  Future<void> fijarVelocidad(double v, {bool guardar = true}) async {
    velocidad = v.clamp(0.25, 3.0);
    for (final m in [_a, _b]) {
      await m.player.setRate(velocidad);
    }
    if (_fundido?['plan'] != null) _fundido!['tasa'] = 0.0; // la que entra vuelve a su velocidad del plan
    if (guardar) await ajustes.poner('velocidad', velocidad);
    notifyListeners();
  }

  // ------------------------------------------------------------ modo estudio

  /// Mientras es true: sin transiciones DJ, con fundido suave de al menos 5 s,
  /// sin radio automatica (la cola es la del perfil y no cambia de estilo).
  bool modoEstudio = false;
  double _factorEstudio = 1;
  String? _repetirAntes;
  bool? _aleatorioAntes;

  bool get _autoplay => ajustes.sino('autoplay') && !modoEstudio;

  /// Segundos de fundido entre canciones: en modo estudio, nunca menos de 5.
  int get _crossfade {
    final c = ajustes.entero('crossfade');
    return modoEstudio ? max(5, c) : c;
  }

  /// Cuanto de su volumen conserva la musica (1 = todo). Lo baja el modo estudio
  /// durante los bloques de enfoque o los descansos.
  double get factorEstudio => _factorEstudio;

  Future<void> fijarFactorEstudio(double f) async {
    _factorEstudio = f.clamp(0.0, 1.0);
    if (_fundido == null && _traspaso == null && _activo.fuente != null) {
      try {
        await _activo.fijarVolumen(_salida);
      } catch (_) {}
    }
    notifyListeners();
  }

  /// Pone a sonar la cola de un perfil de estudio: en orden, en bucle y sin
  /// que el autoplay la cambie de estilo. No toca tus ajustes guardados.
  Future<void> iniciarEstudio(List<Json> pistas, {String titulo = 'Modo estudio'}) async {
    if (pistas.isEmpty) return;
    if (!modoEstudio) {
      _repetirAntes = repetir;
      _aleatorioAntes = aleatorio;
    }
    modoEstudio = true;
    repetir = 'todo';
    aleatorio = false;
    proximas.clear();
    await reproducirLista(pistas,
        contexto: {'tipo': 'estudio', 'id': titulo, 'titulo': titulo}, modo: 'audio');
  }

  /// Sale del modo estudio y devuelve repetir, aleatorio y volumen a como estaban.
  Future<void> salirEstudio() async {
    if (!modoEstudio) return;
    modoEstudio = false;
    repetir = _repetirAntes ?? repetir;
    aleatorio = _aleatorioAntes ?? aleatorio;
    _repetirAntes = null;
    _aleatorioAntes = null;
    await fijarFactorEstudio(1);
  }

  // ------------------------------------------------------------ cola

  Future<void> reproducirLista(List<Json> pistas, {int inicio = 0, Json? contexto,
      bool? aleatorio, String? modo, Duration desde = Duration.zero}) async {
    if (pistas.isEmpty) return;
    if (!_cargandoSet) {
      _pasosSet.clear();
      _probando = false;
    }
    if (aleatorio != null) {
      this.aleatorio = aleatorio;
      await ajustes.poner('aleatorio', aleatorio, avisar: false);
    }
    inicio = inicio.clamp(0, pistas.length - 1);
    original = List.of(pistas);
    this.contexto = contexto;
    if (this.aleatorio) {
      final primera = (aleatorio == true && inicio == 0) ? pistas[Random().nextInt(pistas.length)] : pistas[inicio];
      final resto = pistas.where((p) => !identical(p, primera)).toList()..shuffle();
      secuencia = [primera, ...resto];
      pos = 0;
    } else {
      secuencia = List.of(pistas);
      pos = inicio;
    }
    if (modo != null) this.modo = modo;
    await _cargar(secuencia[pos], inicio: desde);
  }

  /// Reproduce un set de la mesa del Mezclador: las canciones en ese orden y,
  /// entre cada dos, el cambio que pide su paso (cuando entra la siguiente,
  /// cuanto dura y si cambian los graves). Empieza en [desde] de la primera.
  Future<void> reproducirSet(List<PasoMezcla> pasos, {String titulo = 'Tu mezcla',
      Duration desde = Duration.zero, Map<String, AnalisisRitmo> ritmo = const {}}) async {
    if (pasos.isEmpty) return;
    _ritmoSet = ritmo;
    final copias = [for (final p in pasos) <String, dynamic>{...p.pista}];
    _cargandoSet = true;
    try {
      _pasosSet.clear();
      for (final (i, c) in copias.indexed) {
        _pasosSet[c] = pasos[i];
      }
      proximas.clear();
      await reproducirLista(copias,
          contexto: {'tipo': 'mezcla', 'id': titulo, 'titulo': titulo},
          aleatorio: false, modo: 'audio', desde: desde);
    } finally {
      _cargandoSet = false;
    }
  }

  /// Prueba un solo paso: empieza unos segundos antes del cambio de [paso] y
  /// deja oir como entra [siguiente]. Al acabar el cambio se pausa sola.
  Future<void> probarPaso(PasoMezcla paso, Json siguiente,
      {Map<String, AnalisisRitmo> ritmo = const {}}) async {
    if (paso.duracionPista <= 0) {
      return _aviso('No se sabe cuánto dura esa canción, así que no se puede probar el cambio.');
    }
    // el enlace de la siguiente, listo antes de empezar, para que el cambio no se pierda
    final vid = '${siguiente['video_id'] ?? ''}';
    if (vid.isNotEmpty && !coleccion.estaDescargada(siguiente)) {
      try {
        await streams.resolver(vid, video: false, calidad: _calidadAudio, codec: _codecVideo);
      } catch (_) {}
    }
    final desde = max(0.0, paso.inicioDelCambio - 6);
    await reproducirSet([
      paso,
      PasoMezcla(pista: siguiente),
    ], titulo: 'Prueba del cambio', desde: Duration(seconds: desde.round()), ritmo: ritmo);
    _probando = true;
  }

  Future<void> reproducirPista(Json pista, {Json? contexto, String? modo, bool conRadio = true}) async {
    _pasosSet.clear();
    _probando = false;
    original = [pista];
    secuencia = [pista];
    pos = 0;
    this.contexto = contexto ??
        {'tipo': 'radio', 'id': pista['video_id'] ?? pista['clave'], 'titulo': 'Radio de ${pista['titulo']}',
         'miniatura': pista['miniatura'] ?? ''};
    if (modo != null) this.modo = modo;
    await _cargar(pista);
    if (conRadio && '${pista['video_id'] ?? ''}'.isNotEmpty && _autoplay) {
      _pedirRadio(pista);
    } else if (conRadio && _autoplay && MusicaLibre.es(pista)) {
      unawaited(_pedirRadioLibre(pista));
    }
  }

  Future<void> iniciarRadio(Json pista) => reproducirPista(pista,
      contexto: {'tipo': 'radio', 'id': pista['video_id'], 'titulo': 'Radio de ${pista['titulo']}',
                 'miniatura': pista['miniatura'] ?? ''});

  Future<void> reproducirRadioId(String playlistId, String titulo) async {
    _aviso('Preparando la radio…');
    try {
      final nombre = titulo.replaceFirst(RegExp(r'^Radio de\s+', caseSensitive: false), '').trim();
      final datos = await Catalogo.radio(playlistId: playlistId, respaldo: nombre == 'Radio' ? '' : nombre)
          .timeout(const Duration(seconds: 40));
      final pistas = List<Json>.from(datos['pistas'] as List);
      if (pistas.isEmpty) return _aviso('Esa radio no tiene canciones ahora mismo.');
      await reproducirLista(pistas, contexto: {'tipo': 'radio', 'id': playlistId, 'titulo': titulo,
          'miniatura': '${pistas.first['miniatura'] ?? ''}'});
    } catch (e) {
      _aviso('$e');
    }
  }

  void agregarACola(List<Json> pistas) {
    if (pistas.isEmpty) return;
    if (actual == null) {
      reproducirLista(pistas, contexto: {'tipo': 'cola', 'id': '', 'titulo': 'Tu cola'});
      return;
    }
    final repetida = _yaSonoEnSesion(pistas);
    proximas.addAll(pistas);
    notifyListeners();
    _aviso(repetida ?? (pistas.length == 1 ? 'Añadido a la cola' : '${pistas.length} canciones añadidas a la cola'));
  }

  /// Lo que ya sonó en esta sesión (la de ahora incluida), como el `sonadas()` de la PC.
  List<Json> get sonadas => pos < 0 ? const [] : secuencia.take(pos + 1).toList();

  /// Si alguna de [pistas] ya sonó en esta sesión, la frase para avisarlo (se añade igual: tú mandas).
  String? _yaSonoEnSesion(List<Json> pistas) {
    final ya = [for (final p in pistas) if (set_dj.yaSono(p, sonadas)) p];
    if (ya.isEmpty) return null;
    return ya.length == 1
        ? '«${ya.first['titulo'] ?? 'Esa canción'}» ya sonó en esta sesión: se añadió igualmente'
        : '${ya.length} de esas canciones ya sonaron en esta sesión: se añadieron igualmente';
  }

  void reproducirDespues(List<Json> pistas) {
    if (pistas.isEmpty) return;
    if (actual == null) {
      reproducirLista(pistas);
      return;
    }
    final repetida = _yaSonoEnSesion(pistas);
    proximas.insertAll(0, pistas);
    notifyListeners();
    _aviso(repetida ?? 'Sonará a continuación');
  }

  void quitarProxima(int i) {
    if (i >= 0 && i < proximas.length) {
      proximas.removeAt(i);
      notifyListeners();
    }
  }

  void vaciarProximas() {
    proximas.clear();
    notifyListeners();
  }

  void insertarProxima(int i, Json p) {
    proximas.insert(i.clamp(0, proximas.length), p);
    notifyListeners();
  }

  /// «Tocar después de esta»: [p] suena justo detrás de lo que suena ahora
  /// (si ya estaba en la cola, se mueve en vez de repetirse).
  void tocarDespues(Json p) {
    if (actual == null) {
      reproducirLista([p]);
      return;
    }
    final repetida = _yaSonoEnSesion([p]);
    cola.tocarDespues(proximas, secuencia, original, pos, p);
    notifyListeners();
    _aviso(repetida ?? 'Sonará a continuación');
  }

  /// Pone [p] justo detrás de [despues] en la cola (para levantar la energía o elegir «¿Qué sigue?»).
  void moverDetrasDe(Json p, Json? despues) {
    if (actual == null) return;
    cola.moverDetrasDe(proximas, secuencia, original, pos, p, despues, actual: actual);
    notifyListeners();
  }

  /// Mueve una canción del contexto que aún no ha sonado (índices absolutos).
  void moverEnSecuencia(int de, int a) {
    if (cola.moverEnSecuencia(secuencia, pos, de, a)) notifyListeners();
  }

  /// Pone delante en lo que sigue las que cumplen [cual] (null = el orden de siempre).
  /// Devuelve cuántas son; nada se quita.
  int ordenarSiguientes(bool Function(Json)? cual) {
    if (cual != null) {
      final n = cola.adelantar(secuencia, pos, cual);
      if (n > 0) notifyListeners();
      return n;
    }
    if (pos < 0 || pos + 1 >= secuencia.length || aleatorio) return 0;
    final pendientes = secuencia.sublist(pos + 1);
    final quedan = pendientes.toSet();
    final ordenados = original.where(quedan.contains).toList();
    final vistas = ordenados.toSet();
    secuencia = [
      ...secuencia.sublist(0, pos + 1),
      for (final p in pendientes) if (!vistas.contains(p)) p,
      ...ordenados,
    ];
    notifyListeners();
    return ordenados.length;
  }

  /// Vuelve a poner en [absoluto] una canción quitada con [quitarDeSecuencia].
  void insertarEnSecuencia(int absoluto, Json p) {
    secuencia.insert(absoluto.clamp(pos + 1, secuencia.length), p);
    if (!original.any((x) => identical(x, p))) original.add(p);
    notifyListeners();
  }

  void moverProxima(int de, int a) {
    if (de < 0 || de >= proximas.length) return;
    final p = proximas.removeAt(de);
    proximas.insert(a.clamp(0, proximas.length), p);
    notifyListeners();
  }

  void quitarDeSecuencia(int absoluto) {
    if (absoluto > pos && absoluto < secuencia.length) {
      final p = secuencia.removeAt(absoluto);
      original.removeWhere((x) => identical(x, p));
      notifyListeners();
    }
  }

  Future<void> saltarAProxima(int i) async {
    if (i < 0 || i >= proximas.length) return;
    final p = proximas.removeAt(i);
    proximas.removeRange(0, i);
    secuencia.insert(pos + 1, p);
    pos++;
    await _cargar(p);
  }

  Future<void> saltarA(int absoluto) async {
    if (absoluto < 0 || absoluto >= secuencia.length) return;
    pos = absoluto;
    await _cargar(secuencia[pos]);
  }

  List<Json> get siguientesDeContexto =>
      secuencia.sublist(min(pos + 1, secuencia.length), min(pos + 81, secuencia.length));

  Future<bool> alternarAleatorio() async {
    aleatorio = !aleatorio;
    await ajustes.poner('aleatorio', aleatorio, avisar: false);
    if (secuencia.isNotEmpty && pos >= 0) {
      final hechas = secuencia.sublist(0, pos + 1);
      final pendientes = secuencia.sublist(pos + 1);
      if (aleatorio) {
        pendientes.shuffle();
        secuencia = [...hechas, ...pendientes];
      } else {
        final enOriginal = original.toSet();
        final manuales = pendientes.where((p) => !enOriginal.contains(p)).toList();
        final quedan = pendientes.toSet();
        final ordenados = original.where(quedan.contains).toList();
        secuencia = [...hechas, ...manuales, ...ordenados];
      }
    }
    notifyListeners();
    return aleatorio;
  }

  Future<String> ciclarRepetir() async {
    const orden = ['no', 'todo', 'una'];
    repetir = orden[(orden.indexOf(repetir) + 1) % 3];
    await ajustes.poner('repetir', repetir, avisar: false);
    notifyListeners();
    return repetir;
  }

  // ------------------------------------------------------------ transporte

  Future<void> alternar() async {
    if (_traspaso != null) await _terminarTraspaso(true);
    if (actual == null) return;
    if (estado == EstadoRepro.parado) {
      await _cargar(actual!, inicio: posicion.value);
      return;
    }
    if (cast.activo) return estado == EstadoRepro.pausa ? reanudar() : pausar();
    if (_activo.player.state.playing) {
      await pausar();
    } else {
      await reanudar();
    }
  }

  /// En un fundido o traspaso no se suaviza (ya tienen su propio volumen).
  /// (En la web con la pantalla apagada los relojes van lentos: allí se corta en seco.)
  bool get _puedeSuavizar =>
      _fundido == null && _traspaso == null && _activo.fuente != null && !SesionMedios.oculta;

  Future<void> pausar() async {
    if (cast.activo) return cast.pausar();
    if (!_puedeSuavizar || !_activo.player.state.playing) {
      _suave.cancelar();
      await _activo.player.pause();
      // en una mezcla al compás se paran las dos (siguen amarradas al volver)
      if (_fundido?['plan'] != null) await (_fundido!['saliente'] as _Motor).player.pause();
      if (_fundido == null && _traspaso == null && _activo.fuente != null) {
        await _activo.fijarVolumen(_salida);
      }
      return;
    }
    await _suave.pausar();
  }

  Future<void> reanudar() async {
    if (actual == null) return;
    if (estado == EstadoRepro.parado) {
      await _cargar(actual!, inicio: posicion.value);
    } else if (cast.activo) {
      await cast.reanudar();
    } else if (!_puedeSuavizar) {
      _suave.cancelar();
      if (_fundido?['plan'] != null) unawaited((_fundido!['saliente'] as _Motor).player.play());
      await _activo.player.play();
    } else {
      await _suave.reanudar(sonaba: _activo.player.state.playing);
    }
  }

  Future<void> detener() async {
    if (cast.activo) unawaited(cast.parar());
    _suave.cancelar();
    _traspaso = null;
    _cortarFundido();
    _desarmarDj();
    _revivir?.cancel();
    await _a.detener();
    await _b.detener();
    _fijarEstado(EstadoRepro.parado);
  }

  Future<void> buscar(Duration p) async {
    if (cast.activo) {
      posicion.value = p;
      return cast.irA(p);
    }
    if (_traspaso != null) await _terminarTraspaso(true);
    await _activo.player.seek(p);
    posicion.value = p;
  }

  Future<void> avanzar(int segundos) =>
      buscar(Duration(milliseconds: max(0, posicion.value.inMilliseconds + segundos * 1000)));

  /// Tu gusto, para limpiar la radio automatica (se recalcula cada 10 min).
  Gusto? _gusto;
  DateTime _gustoDe = DateTime(2000);

  Future<Gusto?> _gustoActual() async {
    if (_gusto != null && DateTime.now().difference(_gustoDe) < const Duration(minutes: 10)) return _gusto;
    try {
      _gusto = await Recomendador.gusto(coleccion);
      _gustoDe = DateTime.now();
    } catch (_) {}
    return _gusto;
  }

  /// Sin internet (o con una red que no responde) solo suena lo descargado: ver sin_internet.dart.
  final EstadoInternet internet = EstadoInternet();

  /// ¿Esta canción suena sin internet? (archivo propio en el teléfono)
  bool suenaSinRed(Json p) {
    final archivo = p['archivo'] as String?;
    if (archivo != null && archivo.isNotEmpty) {
      // la música de la comunidad trae un enlace como «archivo»: eso necesita internet
      if (archivo.startsWith('http://') || archivo.startsWith('https://')) return false;
      return coleccion.estaDescargada(p);
    }
    return coleccion.copiaLocal(p['video_id'] as String?) != null || _copiaPrevia(p) != null;
  }

  /// ¿Suena en el navegador con el teléfono bloqueado? (todo menos YouTube)
  bool _suenaEnReposo(Json p) => suenaBloqueada(p) || coleccion.estaDescargada(p);

  /// La próxima de la cola que suena con el teléfono bloqueado. Si no hay, la cola queda como estaba.
  Json? _siguienteEnReposo() {
    final i = proximas.indexWhere(_suenaEnReposo);
    if (i >= 0) {
      final p = proximas.removeAt(i);
      secuencia.insert(pos + 1, p);
      pos++;
      return p;
    }
    final j = secuencia.indexWhere(_suenaEnReposo, pos + 1);
    if (j < 0) return null;
    pos = j;
    return secuencia[j];
  }

  /// Avanza la cola hasta la próxima canción que suena sin internet (null: no queda ninguna).
  Json? _avanzarHastaDescargada() {
    final tope = secuencia.length + proximas.length + 1;
    for (var i = 0; i < tope; i++) {
      final o = _avanzar();
      if (o == null) return null;
      if (suenaSinRed(o)) return o;
    }
    return null;
  }

  /// Sin internet y sin más descargadas en la cola: sigue con otras canciones descargadas
  /// (al azar, primero las que no sonaron hace poco), como una radio sin conexión.
  Future<void> _seguirConDescargadas() async {
    List<Json> todas;
    try {
      todas = await coleccion.descargadas(soloAudio: null);
    } catch (_) {
      todas = const [];
    }
    final recientes = {
      for (final p in secuencia.skip(max(0, secuencia.length - 40))) '${p['archivo'] ?? p['video_id']}'
    };
    var candidatas = [for (final p in todas) if (!recientes.contains('${p['archivo'] ?? p['video_id']}')) p];
    if (candidatas.isEmpty) candidatas = List.of(todas);
    if (candidatas.isEmpty) {
      _aviso('Sin internet solo suena lo descargado, y no tienes canciones descargadas.');
      await detener();
      return;
    }
    candidatas.shuffle();
    final nuevas = [for (final p in candidatas.take(25)) {...p, '_auto': true}];
    secuencia.addAll(nuevas);
    original.addAll(nuevas);
    notifyListeners();
    _aviso('Sin internet: sigue con tu música descargada.');
    final o = _avanzar();
    if (o == null) {
      await detener();
      return;
    }
    await _cargar(o);
  }

  /// [porFallo]: la canción no pudo sonar (no se anota como salto ni se repite con «repetir una»).
  Future<void> siguiente({bool automatico = false, bool porFallo = false}) async {
    if (actual == null) return;
    // saltar antes de que cuente como escuchada: el recomendador lo aprende
    if (!automatico && !porFallo && !_escuchaContada && posicion.value < const Duration(seconds: 30) &&
        '${actual!['video_id'] ?? ''}'.isNotEmpty && (fuente?.local != true || _suenaPrevia)) {
      unawaited(Recomendador.anotarSalto(coleccion, actual!).catchError((_) {}));
      // el salto se aplica tambien al gusto en memoria (sin releer el historial)
      _gusto = _gusto?.conSalto(actual!);
    }
    if (automatico && !porFallo && repetir == 'una') {
      await _cargar(actual!);
      return;
    }
    var objetivo = _avanzar();
    // web con el teléfono bloqueado: YouTube no arranca, así que se sigue con lo próximo de la
    // cola que sí puede (tu música y la de la comunidad); si no queda, se espera a que vuelva
    if (objetivo != null && automatico && SesionMedios.oculta && SesionMedios.esTelefono && !_suenaEnReposo(objetivo)) {
      final puede = _siguienteEnReposo();
      if (puede != null) objetivo = puede;
    }
    // sin internet no se prueban una por una las que no están descargadas: se salta a la próxima
    // descargada y, si no queda, sigue con otras descargas
    if (objetivo != null && internet.sinInternet && !suenaSinRed(objetivo)) {
      objetivo = _avanzarHastaDescargada();
      if (objetivo == null) {
        if (sonandoSet) {
          await detener();
        } else {
          await _seguirConDescargadas();
        }
        return;
      }
    }
    if (objetivo == null) {
      if (sonandoSet) {
        // se acabo el set: no se le pega una radio detras
        await detener();
        return;
      }
      if (_autoplay && internet.sinInternet) {
        await _seguirConDescargadas();
      } else if (_autoplay && '${actual!['video_id'] ?? ''}'.isNotEmpty) {
        // mientras llega la radio se sigue «cargando» (primer plano para Android, ver [_alSonar])
        if (automatico) _fijarEstado(EstadoRepro.cargando);
        _pedirRadio(actual!, ySeguir: true);
      } else if (_autoplay && MusicaLibre.es(actual)) {
        if (automatico) _fijarEstado(EstadoRepro.cargando);
        await _pedirRadioLibre(actual!, ySeguir: true);
      } else {
        await detener();
      }
      return;
    }
    await _cargar(objetivo);
  }

  Future<void> anterior() async {
    if (actual == null) return;
    if (posicion.value > const Duration(seconds: 4) || pos <= 0) {
      await buscar(Duration.zero);
      return;
    }
    pos--;
    await _cargar(secuencia[pos]);
  }

  Json? _mirarSiguiente() {
    if (repetir == 'una') return actual;
    if (proximas.isNotEmpty) return proximas.first;
    if (pos + 1 < secuencia.length) return secuencia[pos + 1];
    if (repetir == 'todo' && secuencia.isNotEmpty) return secuencia.first;
    return null;
  }

  Json? _avanzar() {
    if (proximas.isNotEmpty) {
      final p = proximas.removeAt(0);
      secuencia.insert(pos + 1, p);
      pos++;
      return p;
    }
    if (pos + 1 < secuencia.length) {
      pos++;
      return secuencia[pos];
    }
    if (repetir == 'todo' && secuencia.isNotEmpty) {
      if (aleatorio) secuencia.shuffle();
      pos = 0;
      return secuencia.first;
    }
    return null;
  }

  bool _buscandoLibre = false;

  /// Alguien pidió seguir con la radio mientras ya se buscaba (al acabar la cola): la que está en
  /// marcha sigue al terminar. Antes esa petición se perdía y la música se quedaba parada.
  bool _seguirTrasLibre = false;
  bool _seguirTrasRadio = false;

  /// Música libre (Audius): más canciones parecidas detrás, para que no pare.
  Future<void> _pedirRadioLibre(Json pista, {bool ySeguir = false}) async {
    if (ySeguir) _seguirTrasLibre = true;
    if (_buscandoLibre) return;
    _buscandoLibre = true;
    final gen = _gen;
    try {
      final nuevas = [
        for (final p in await MusicaLibre.parecidas(pista, sin: {for (final x in secuencia) '${x['clave']}'}))
          {...p, '_auto': true}
      ];
      // mientras se buscaban pudo elegirse otra cosa: no se le pega nada detrás
      if (!secuencia.any((x) => identical(x, pista))) return;
      secuencia.addAll(nuevas);
      original.addAll(nuevas);
      notifyListeners();
      final seguir = _seguirTrasLibre;
      _seguirTrasLibre = false;
      if (seguir && gen == _gen) nuevas.isEmpty ? await detener() : await siguiente();
    } finally {
      _buscandoLibre = false;
      _seguirTrasLibre = false;
    }
  }

  Future<void> _pedirRadio(Json pista, {bool ySeguir = false}) async {
    if (ySeguir) _seguirTrasRadio = true;
    if (_buscandoRadio) return;
    _buscandoRadio = true;
    final gen = _gen;
    try {
      // con tope de tiempo: si YouTube Music no contesta, la radio no se queda colgada ni deja
      // cerrada la puerta a pedirla otra vez
      final datos = await Catalogo.radio(videoId: '${pista['video_id']}', respaldo: '${pista['artista'] ?? ''}'.trim())
          .timeout(const Duration(seconds: 40));
      final vistos = secuencia.map((p) => p['video_id']).toSet();
      final nuevas = <Json>[];
      var candidatas = List<Json>.from(datos['pistas'] as List);
      // afinada con tu gusto: sin lo saltado ni lo de las ultimas ~50, sin tandas del
      // mismo artista y con ~20 % de artistas nuevos afines
      final g = await _gustoActual();
      if (g != null) {
        final yaEnCola = {for (final p in secuencia) '${p['video_id']}'};
        final ordenadas = Recomendador.prepararRadio(pista, candidatas, g,
            vistos: yaEnCola, azar: '${pista['video_id']}'.hashCode);
        // si el filtro deja la cola casi vacia, se usa la radio sin afinar
        candidatas = ordenadas.length >= 4 ? ordenadas : Recomendador.limpiarRadio(candidatas, g);
      }
      // tampoco otra subida de la misma canción («(Official Video)», «(Audio)»…) ni la que suena
      final titulos = {for (final p in secuencia) '${set_dj.tituloBase(p)}|${set_dj.artistaPrincipal(p)}'};
      for (final p in candidatas) {
        final t = '${set_dj.tituloBase(p)}|${set_dj.artistaPrincipal(p)}';
        if (p['video_id'] != null && !vistos.contains(p['video_id']) && (t.startsWith('|') || titulos.add(t))) {
          nuevas.add({...p, '_auto': true});
          vistos.add(p['video_id']);
        }
      }
      secuencia.addAll(nuevas);
      original.addAll(nuevas);
      notifyListeners();
      final seguir = _seguirTrasRadio;
      _seguirTrasRadio = false;
      if (seguir && gen == _gen && nuevas.isNotEmpty) await siguiente();
      if (seguir && nuevas.isEmpty) await detener();
    } catch (e) {
      final seguir = _seguirTrasRadio;
      _seguirTrasRadio = false;
      if (seguir && gen == _gen && (internet.sinInternet || esFalloDeRed(e))) {
        // sin internet no hay radio, pero sí lo descargado
        internet.fallo();
        await _seguirConDescargadas();
      } else if (seguir) {
        _aviso(e is CatalogoError ? '$e' : 'No pude seguir con canciones parecidas. Revisa tu conexión.');
        await detener();
      }
    } finally {
      _buscandoRadio = false;
      _seguirTrasRadio = false;
    }
  }

  // ------------------------------------------------------------ modo

  /// Cancion <-> video sin perder el punto ni dejar silencio: lo que suena
  /// sigue hasta que el video tiene imagen en el mismo punto.
  Future<void> cambiarModo(String nuevo) async {
    // el motor de respaldo de Android solo suena (sin imagen)
    if (nuevo == 'video' && motorRespaldo) {
      _aviso('En este teléfono el video está apagado: suena con el motor de respaldo (Ajustes › Motor de sonido).');
      return;
    }
    if (nuevo == modo || actual == null) {
      modo = nuevo;
      notifyListeners();
      return;
    }
    final sonando = estado == EstadoRepro.sonando;
    modo = nuevo;
    if (sonando) {
      _traspaso = {'saliente': _activo, 'objetivo': null, 'inicio': DateTime.now()};
      _vigilarTraspaso();
    }
    notifyListeners();
    await _cargar(actual!, inicio: posicion.value, pausado: estado == EstadoRepro.pausa, mismo: true);
  }

  Future<void> cambiarCalidadVideo(String alto, {bool guardar = true}) async {
    if (guardar) {
      await ajustes.poner('calidad_video', alto, avisar: false);
      _calidadForzada = null;
    } else {
      _calidadForzada = alto;
    }
    if (modo == 'video' && actual != null) {
      if (estado == EstadoRepro.sonando) {
        _traspaso = {'saliente': _activo, 'objetivo': null, 'inicio': DateTime.now()};
        _vigilarTraspaso();
      }
      await _cargar(actual!, inicio: posicion.value, mismo: true, forzarStream: true);
    }
  }

  // ------------------------------------------------------------ carga

  /// Cuantas veces se pidio un enlace nuevo para la pista actual (ver [_alError]).
  /// El freno de las recargas (enlace vencido, red caída, atasco, corte): ver guarda_recargas.dart.
  final GuardaRecargas _guarda = GuardaRecargas();

  /// Para las pruebas y el informe: cuántas veces se recargó la canción que suena.
  int get recargasCancion => _guarda.recargasCancion;

  String _claveGuarda(Json p) => '${p['clave'] ?? p['video_id'] ?? ''}';

  Future<void> _cargar(Json pista, {Duration inicio = Duration.zero, bool pausado = false,
      bool mismo = false, bool forzarStream = false, int intento = 0}) async {
    // en modo video, las dos pantallas listas antes de abrir (traspaso sin negro)
    if (modo == 'video') {
      _a.video;
      _b.video;
    }
    _suave.cancelar();
    _cortarFundido();
    _desarmarDj(); // la que estaba lista para entrar ya no toca
    _regresoDj?.cancel();
    final gen = ++_gen;
    // una cancion larga (set, mix) que dejaste a medias: se retoma desde ahi
    if (intento == 0 && !mismo && inicio == Duration.zero && _traspaso == null && !sonandoSet && !_probando) {
      final dur = Duration(seconds: segundosDe(pista['duracion']));
      if (pideRetomar(dur)) {
        try {
          final p = await _retomar.punto(_claveRetomar(pista), dur);
          if (gen != _gen) return;
          if (p != null) {
            inicio = p;
            _aviso(avisoRetomado);
          }
        } catch (_) {}
      }
    }
    final cambio = !identical(pista, actual) || !mismo;
    actual = pista;
    // otra canción, o la misma elegida otra vez: su freno de recargas empieza de cero
    if (intento == 0 && !mismo) _guarda.nuevaCancion(_claveGuarda(pista), forzar: true);
    if (cambio) {
      _escuchaContada = false;
      _segmentos = [];
      _tramosDj = _tramosGuardados(pista);
      _silencioFinal.reiniciar();
      _calidadForzada = null;
      duracion.value = Duration(seconds: segundosDe(pista['duracion']));
      posicion.value = inicio;
      _ultimoGuardado = DateTime(2000); // otra canción: la sesión se guarda en cuanto suene
    }
    if (_traspaso == null) _fijarEstado(EstadoRepro.cargando);
    notifyListeners();

    final querVideo = modo == 'video';
    String? local;
    var previa = false;
    if (!forzarStream) {
      final archivo = pista['archivo'] as String?;
      if (archivo != null && archivo.isNotEmpty && coleccion.estaDescargada(pista)) {
        if (!(querVideo && pista['es_audio'] == true)) local = archivo;
      } else if (ajustes.sino('preferir_descargado') || internet.sinInternet) {
        local = coleccion.copiaLocal(pista['video_id'] as String?, conVideo: querVideo)?['archivo'] as String?;
        // sin internet, en modo video vale la copia de solo audio: mejor que no suene nada
        if (local == null && internet.sinInternet) {
          local = coleccion.copiaLocal(pista['video_id'] as String?)?['archivo'] as String?;
        }
      }
      // la adelantada con wifi (solo sonido): sin gastar datos ni depender de la señal
      if (local == null && !querVideo) {
        local = _copiaPrevia(pista, usar: true);
        previa = local != null;
      }
    }
    Fuente f;
    if (local != null) {
      f = Fuente.archivo(local, videoId: '${pista['video_id'] ?? ''}', previa: previa);
    } else {
      final original = '${pista['video_id'] ?? ''}';
      // si YouTube dijo que ese video no se puede reproducir, suena otra subida de la misma canción
      final vid = _videoAlterno[original] ?? original;
      final directa = '${pista['url_directa'] ?? ''}';
      if (vid.isEmpty && !directa.startsWith('http')) {
        _fijarEstado(EstadoRepro.parado);
        return _aviso('No hay de dónde reproducir esta pista.');
      }
      try {
        f = vid.isEmpty
            // música de la comunidad guardada en una lista (la nube no guarda «archivo»)
            ? Fuente.archivo(directa)
            : await streams.resolver(vid, video: querVideo,
            calidad: querVideo ? (_calidadForzada ?? ajustes.texto('calidad_video')) : _calidadAudio,
            codec: _codecVideo, intento: intento)
            // con una red que no responde el enlace podía tardar minutos: la canción no se queda
            // «cargando»; se da por fallo de red
            .timeout(const Duration(seconds: 20));
        internet.exito();
      } catch (e) {
        if (gen != _gen) return;
        if (esFalloDeRed(e) || internet.sinInternet) {
          internet.fallo();
          if (_traspaso != null) {
            await _terminarTraspaso(false, volverAAudio: true);
            return _aviso('Sin internet: sigue la canción sin el video.');
          }
          // «cargando» y no «parado»: en seguida suena otra y Android no debe sacar a Caudal de primer plano
          _fijarEstado(EstadoRepro.cargando);
          _aviso('Sin internet: «${pista['titulo'] ?? 'esa canción'}» no está descargada. Suena lo descargado.');
          Timer(const Duration(milliseconds: 600), () {
            if (gen == _gen) siguiente(porFallo: true);
          });
          return;
        }
        if (_traspaso != null) {
          await _terminarTraspaso(false, volverAAudio: true);
          return _aviso('No se pudo abrir el video; sigue la canción.');
        }
        // YouTube dijo «inicia sesión» (frenó la conexión o es un videoclip con edad): escuchar
        // música nunca pide cuenta, así que se resuelve sin ella (bloqueo_youtube.dart)
        final bloqueo = bloqueoDeYoutube(e);
        if (bloqueo != null) {
          // 1) la copia descargada de esa canción, si la hay
          final copia = coleccion.copiaLocal(original, conVideo: querVideo)?['archivo'] as String? ??
              (querVideo ? null : coleccion.copiaLocal(original)?['archivo'] as String?);
          if (copia != null) {
            if (gen != _gen) return;
            return _arrancar(gen, Fuente.archivo(copia, videoId: original), inicio, pausado);
          }
          // 2) frenazo: un respiro y otra vez con una identidad anónima nueva (una vez por canción)
          final antes = _reintentoBloqueo[vid];
          if (bloqueo == BloqueoYoutube.bot &&
              (antes == null || DateTime.now().difference(antes) > const Duration(minutes: 3))) {
            _reintentoBloqueo[vid] = DateTime.now();
            if (_reintentoBloqueo.length > 200) _reintentoBloqueo.clear();
            streams.olvidar(vid);
            streams.motor.renovarIdentidad();
            await Future<void>.delayed(const Duration(milliseconds: 2500));
            if (gen != _gen) return;
            return _cargar(pista, inicio: inicio, pausado: pausado, mismo: mismo, forzarStream: forzarStream, intento: 1);
          }
        }
        // «video no reproducible» o bloqueado: se busca otra subida de la misma canción antes de
        // rendirse (la versión «canción» de YouTube Music no lleva la restricción del videoclip)
        if (!_videoAlterno.containsKey(original) &&
            (bloqueo != null ||
                RegExp(r'unplayable|unavailable|restricted|private|ninguna pista|no dio ninguna', caseSensitive: false).hasMatch('$e'))) {
          final otro = await _buscarAlterno(pista, original);
          if (gen != _gen) return;
          if (otro != null) {
            _videoAlterno[original] = otro;
            return _cargar(pista, inicio: inicio, pausado: pausado, mismo: mismo, forzarStream: forzarStream, intento: 0);
          }
          _videoAlterno[original] = ''; // no hay otra: que no vuelva a buscar
        }
        final hayMas = proximas.isNotEmpty || pos + 1 < secuencia.length;
        // si sigue otra, «cargando»: Android no saca a Caudal de primer plano entre las dos
        _fijarEstado(hayMas ? EstadoRepro.cargando : EstadoRepro.parado);
        _aviso(bloqueo != null
            // nunca «inicia sesión»: Caudal no pide cuenta para escuchar
            ? avisoBloqueo(bloqueo, titulo: '${pista['titulo'] ?? ''}', sigue: hayMas)
            : 'No se pudo reproducir: ${'$e'.split('\n').first}');
        if (hayMas) {
          Timer(const Duration(milliseconds: 1500), () {
            if (gen == _gen) siguiente();
          });
        }
        return;
      }
    }
    if (gen != _gen) return;
    // conectado a una tele: la canción suena allí y no en el teléfono
    if (cast.activo) {
      _traspaso = null;
      fuente = f;
      notifyListeners();
      return cast.enviar(pista, f, inicio: inicio, pausado: pausado);
    }
    await _arrancar(gen, f, inicio, pausado);
  }

  /// Videos que YouTube no deja reproducir → otra subida de la misma canción.
  final Map<String, String> _videoAlterno = {};

  /// Cuándo se reintentó cada video tras un frenazo de YouTube (uno cada 3 min, no en bucle).
  final Map<String, DateTime> _reintentoBloqueo = {};

  /// Otra subida de LA MISMA canción (elegir_letra.dart: mismo título, artista, versión y duración).
  /// Antes valía el primer resultado: sonaba otra canción con la portada y el título de la elegida.
  Future<String?> _buscarAlterno(Json pista, String malo) => ElegirLetra.buscarOtraSubida(pista, malo,
      (texto, filtro) => Catalogo.buscar(texto, filtro: filtro, limite: 8).timeout(const Duration(seconds: 12)));

  Future<void> _arrancar(int gen, Fuente f, Duration inicio, bool pausado) async {
    fuente = f;
    final t = _traspaso;
    if (t != null) {
      // el nuevo motor carga EN PAUSA un poco por delante; cuando lo que suena
      // llega a ese punto, arranca y el viejo se apaga a la vez
      final saliente = t['saliente'] as _Motor;
      final entrante = identical(saliente, _a) ? _b : _a;
      _usaA = identical(entrante, _a);
      final objetivo = saliente.player.state.position +
          Duration(milliseconds: ((_estCarga + 0.6) * 1000).round());
      t['objetivo'] = objetivo;
      t['listo'] = false;
      t['desde'] = DateTime.now();
      await entrante.prepararSalida(); // suena junto al que sale: nunca dos AudioTrack
      await _prepararGanancia(entrante, f);
      await entrante.abrir(f, inicio: objetivo, pausado: true, volumen: 0, velocidad: velocidad,
          video: modo == 'video');
    } else {
      // en segundo plano, si el motor que suena tiene pantalla de video y el otro no, la canción nueva
      // va en el otro: el de la pantalla queda libre y se suelta (ver [_cambiarMotorLibre])
      final cambiar = !kIsWeb && !VidaApp.primerPlano.value && modo != 'video' && _activo.conPantalla &&
          !_otro.conPantalla && _otro.respaldo == _activo.respaldo;
      if (cambiar) _usaA = !_usaA;
      await _apagar(_otro);
      _eq3.remove(_otro);
      _filtroDj.remove(_otro);
      _estiradoDj.remove(_otro);
      // el ecualizador de la cancion (si va en una mezcla); si el motor traia otro, se limpia
      final eq = filtroEq3(_pasosSet[actual]?.eq ?? const [0, 0, 0]);
      // y la cadena del DJ (neutra), puesta ANTES de abrir: en el cambio solo se mueve con af-command
      _estiradoDj.remove(_activo);
      _filtroDj[_activo] = FiltroDj.neutro;
      if (eq != (_eq3[_activo] ?? '') || (_cadenaDjPuesta[_activo] ?? '') != _afDj(_activo)) {
        _eq3[_activo] = eq;
        await _ponerAf(_activo, '');
      }
      await _activo.prepararSalida();
      await _prepararGanancia(_activo, f);
      await _activo.abrir(f, inicio: inicio, pausado: pausado, volumen: _salida, velocidad: velocidad,
          video: modo == 'video');
      if (cambiar) _cambiarMotorLibre();
    }
    notifyListeners();
    _prepararExtras(gen);
  }

  Future<void> _terminarTraspaso(bool completar, {bool volverAAudio = false}) async {
    final t = _traspaso;
    if (t == null) return;
    _traspaso = null;
    final saliente = t['saliente'] as _Motor;
    if (completar) {
      await _activo.fijarVolumen(_salida);
      await _activo.player.play();
      await _apagar(saliente);
      final listoEn = t['listoEn'] as DateTime?;
      final desde = t['desde'] as DateTime?;
      if (listoEn != null && desde != null) {
        final tardo = listoEn.difference(desde).inMilliseconds / 1000.0;
        _estCarga = (_estCarga * 0.6 + tardo * 0.4).clamp(0.4, 6.0);
      }
      _fijarEstado(EstadoRepro.sonando);
    } else {
      final entrante = _activo;
      _usaA = identical(saliente, _a);
      await _apagar(entrante);
      if (volverAAudio) modo = 'audio';
      _fijarEstado(EstadoRepro.sonando);
    }
    notifyListeners();
  }

  void _vigilarTraspaso() {
    Timer.periodic(const Duration(milliseconds: 250), (timer) async {
      final t = _traspaso;
      if (t == null) return timer.cancel();
      if (DateTime.now().difference(t['inicio'] as DateTime) > const Duration(seconds: 5)) {
        timer.cancel();
        final obj = t['objetivo'] as Duration?;
        if (obj != null) {
          final s = (t['saliente'] as _Motor).player.state.position;
          await _activo.player.seek(s > obj ? s : obj);
        }
        await _terminarTraspaso(true);
      }
    });
  }

  void _prepararExtras(int gen) {
    final pista = actual;
    if (pista == null) return;
    // la última de la cola: lo que sigue se pide ya, con tiempo (no al terminar, con la pantalla apagada)
    if (_autoplay && MusicaLibre.es(pista) && proximas.isEmpty && pos + 1 >= secuencia.length && repetir == 'no') {
      unawaited(_pedirRadioLibre(pista));
    }
    final vid = '${pista['video_id'] ?? ''}';
    final saltar = ajustes.sino('sponsorblock');
    if (vid.isNotEmpty && (saltar || _dj)) {
      final cats = saltar && modo == 'video' && ajustes.sino('sponsorblock_videos')
          ? ['sponsor', 'selfpromo', 'interaction', 'music_offtopic']
          : ['music_offtopic'];
      Catalogo.segmentosASaltar(vid, cats).then((lista) {
        if (gen != _gen) return;
        final dur = duracion.value.inSeconds;
        final tramos = _aTramos(lista);
        // las transiciones DJ usan los tramos aunque no se salten
        _tramosDj = tramos.where((t) => t.$3 == 'music_offtopic').toList();
        if (saltar) {
          _segmentos = [
            for (final s in tramos)
              if (dur == 0 || (s.$2 - s.$1) < dur * 0.6) s
          ];
        }
      }).catchError((_) {});
    }
    Timer(const Duration(seconds: 4), () {
      if (gen == _gen) _precargar();
    });
    if (modo == 'audio' && vid.isNotEmpty && pista['archivo'] == null) {
      // el video de esta cancion, listo por si pulsas "Ver el video" (no con la app fuera ni con el ahorro)
      Timer(const Duration(milliseconds: 2500), () {
        if (gen == _gen && VidaApp.primerPlano.value && !Ahorro.i.activo) {
          streams.resolver(vid, video: true, calidad: ajustes.texto('calidad_video'),
              codec: _codecVideo).catchError((_) => Fuente(url: ''));
        }
      });
    }
  }

  void _precargar() {
    final sig = _mirarSiguiente();
    if (sig == null || identical(sig, actual)) return;
    final vid = '${sig['video_id'] ?? ''}';
    if (vid.isNotEmpty && _dj && _tramosSiguiente?.$1 != vid) {
      // donde empieza la musica de la siguiente, para entrar justo ahi
      Catalogo.segmentosASaltar(vid, ['music_offtopic'])
          .then((lista) => _tramosSiguiente = (vid, _aTramos(lista)))
          .catchError((_) => _tramosSiguiente = (vid, <Tramo>[]));
    }
    // con wifi, las próximas se bajan ya a la caché previa (suenan luego sin datos)
    _pedirPrevias();
    if (vid.isEmpty || coleccion.estaDescargada(sig)) return;
    // la adelantada no necesita enlace (si es solo sonido)
    if (modo == 'video' || _copiaPrevia(sig) == null) {
      streams.resolver(vid, video: modo == 'video',
          calidad: modo == 'video' ? ajustes.texto('calidad_video') : _calidadAudio,
          codec: _codecVideo).catchError((_) => Fuente(url: ''));
    }
    if (_autoplay && repetir == 'no' && proximas.isEmpty && !sonandoSet &&
        secuencia.length - pos <= 3 && '${actual?['video_id'] ?? ''}'.isNotEmpty) {
      _pedirRadio(actual!);
    }
  }

  // ------------------------------------------------------------ avisos del motor

  bool _esActual(_Motor m) => identical(m, _activo);

  /// Publica la posicion solo si avanzo un paso (ver [publicarPosicion]):
  /// libmpv avisa muchas veces por segundo y cada aviso reconstruia la barra,
  /// la letra, el mini reproductor y la notificacion.
  void _ponerPosicion(Duration p) {
    if (publicarPosicion(p, posicion.value, fondo: !VidaApp.primerPlano.value)) posicion.value = p;
  }

  void _alPosicion(_Motor m, Duration p) {
    _marcaPos[m] = (p, _relojDj.elapsedMicroseconds); // para saber dónde va cada motor entre avisos (DJ)
    final t = _traspaso;
    if (t != null) {
      if (identical(m, t['saliente'])) {
        _ponerPosicion(p);
        final obj = t['objetivo'] as Duration?;
        if (obj == null) return;
        if (t['listo'] == true && p >= obj - const Duration(milliseconds: 40)) {
          _terminarTraspaso(true);
        } else if (t['listo'] != true && p > obj + const Duration(milliseconds: 300)) {
          final nuevo = p + Duration(milliseconds: ((_estCarga + 1) * 1000).round());
          t['objetivo'] = nuevo;
          _activo.player.seek(nuevo);
        }
      }
      return;
    }
    if (_fundido != null && identical(m, _fundido!['entrante'])) {
      // la nueva manda
    } else if (!_esActual(m)) {
      return;
    }
    // la logica (saltos, fundidos, escucha contada) mira cada aviso; la
    // pantalla solo se entera cada ~200 ms (1 s en segundo plano)
    _ponerPosicion(p);
    // si tras una recarga suena bien un rato, el freno da otra tanda de margen
    if (estado == EstadoRepro.sonando) _guarda.sonando(p);
    final seg = p.inMilliseconds / 1000.0;
    for (final s in _segmentos) {
      if (seg >= s.$1 && seg < s.$2 - 0.5) {
        m.player.seek(Duration(milliseconds: (s.$2 * 1000).round()));
        _aviso('Saltado: ${_nombresSalto[s.$3] ?? 'segmento'}');
        _segmentos = _segmentos.where((x) => x.$1 != s.$1).toList();
        break;
      }
    }
    if (!_escuchaContada && actual != null) {
      final umbral = min(30.0, (duracion.value.inSeconds == 0 ? 60 : duracion.value.inSeconds) / 2);
      if (seg >= umbral) {
        _escuchaContada = true;
        coleccion.registrarEscucha(actual!, contexto);
        unawaited(Recomendador.perdonar(coleccion, actual!).catchError((_) {}));
      }
    }
    final cf = _crossfade;
    final dur = duracion.value.inMilliseconds / 1000.0;
    // con "al terminar la cancion" no se funde con la siguiente: se apaga
    if (modo == 'audio' && _fundido == null && _puedeFundir && dur > 20 && repetir != 'una' && !_apagarAlFinal &&
        estado == EstadoRepro.sonando) {
      final paso = _pasosSet[actual];
      if (paso != null) {
        // la mesa del Mezclador: el cambio que pidio el usuario para este paso; con el ritmo de las dos
        // analizado, al compás de verdad (transicion_dj.dart); si no, como siempre
        if (_mirarSiguiente() != null && !_mezclarAlCompas(seg, dur, paso: paso)) {
          final ritmo = _ritmoSet['${actual?['clave']}'];
          // el cambio empieza en un inicio de compas (si se sabe el tempo); 0,3 s antes por lo que tarda en arrancar el otro motor
          final cuando = momentoDeEntrada(paso, finDeMusica(_tramosDj, dur), ritmo) - 0.3;
          if (seg >= cuando) _empezarFundido(largo: paso.fundidoEfectivo, paso: paso, ritmoSale: ritmo);
        }
      } else if (djEnVivo && _mirarSiguiente() != null) {
        // «DJ en vivo»: la cola suena como un set (sin análisis aún: fundido suave de potencia constante)
        _mezclarAlCompas(seg, dur);
      } else if (_mezclaDj) {
        // «Mezcla DJ»: entra la siguiente `largo` segundos antes del final, con cambio de graves
        final largo = segundosDj(ajustes.entero('mezcla_dj_seg')).toDouble();
        if (dur > largo * 2 + 4 && finDeMusica(_tramosDj, dur) - seg <= largo) {
          _empezarFundido(largo: largo, graves: ajustes.sino('mezcla_dj_graves'));
        }
      } else if (_dj) {
        final largo = duracionFundidoDj(cf);
        if (finDeMusica(_tramosDj, dur) - seg <= largo) {
          _empezarFundido(largo: largo);
        } else if (dur - seg <= 25 && medirNivel && _filtroNivel) {
          // el final se ha quedado en silencio: entra ya la siguiente
          _medirNivelDe(m, (db) {
            if (_silencioFinal.medir(db, DateTime.now()) && _fundido == null && identical(m, _activo)) {
              _empezarFundido(largo: 1.0);
            }
          });
        }
      } else if (cf > 0 && dur - seg <= cf) {
        _empezarFundido();
      }
    }
    if (DateTime.now().difference(_ultimoGuardado) > cadaGuardarSesion(fondo: !VidaApp.primerPlano.value)) {
      guardarSesion();
    }
    if (estado == EstadoRepro.sonando && DateTime.now().difference(_ultimoRetomar) >= cadaGuardarRetomar) {
      _guardarRetomar();
    }
  }

  /// En el navegador de un teléfono no se funde: allí el volumen no se puede tocar y
  /// con la pantalla apagada los relojes van a tirones.
  /// Para poner la letra a tiempo: compara lo que suena con la canción oficial [ref].
  Future<List<TramoCotejo>?> _cotejarLetra(Map<String, dynamic> pista, String ref) async {
    // con el ahorro y datos móviles no se bajan trozos de audio solo para afinar la letra
    if (Ahorro.i.activo && Red.conDatos) return null;
    // que primero suene bien lo que se pidió: la red es para la música
    for (var i = 0; i < 20 && '${actual?['clave']}' == '${pista['clave']}' && estado == EstadoRepro.cargando; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    final f = fuente;
    final mia = '${actual?['clave']}' == '${pista['clave']}' && f != null && f.archivo.isNotEmpty ? f.archivo : '';
    final vid = '${pista['video_id'] ?? ''}';
    if (mia.isEmpty && vid.isEmpty) return null;
    // la pista más ligera y solo los primeros minutos; un segundo intento por si el enlace ya no vale
    for (var i = 0; i < 2; i++) {
      final suena = mia.isNotEmpty ? mia : (await streams.resolver(vid, video: false, calidad: 'ahorro', intento: i)).url;
      final otra = (await streams.resolver(ref, video: false, calidad: 'ahorro', intento: i)).url;
      final r = await CotejoAudio.cotejar(suena, otra);
      if (r != null) return r;
    }
    return null;
  }

  bool get _puedeFundir => !kIsWeb || !(SesionMedios.esTelefono || SesionMedios.oculta);

  void _alDuracion(_Motor m, Duration d) {
    final armado = _armado;
    if (armado != null && identical(m, armado.motor) && d > Duration.zero) armado.cargado = true;
    if (_traspaso != null || !_esActual(m) || d == Duration.zero) return;
    duracion.value = d;
  }

  void _alSonar(_Motor m, bool sonando) {
    final t = _traspaso;
    if (t != null) {
      return;
    }
    if (!_esActual(m) && !(_fundido != null && identical(m, _fundido!['entrante']))) return;
    if (estado == EstadoRepro.parado && !sonando) return;
    // Al acabar la canción mpv avisa «ya no suena» justo antes de «terminó». Eso no es una pausa: si
    // se publicara, Android sacaría a Caudal de primer plano entre canción y canción y, con la app en
    // segundo plano, ya no la deja volver (la cierra por memoria con la música sonando: los «Cierre
    // Android: sistema/poca_memoria · en_segundo_plano» de los informes). Cuenta como «cargando».
    if (!sonando && estado == EstadoRepro.sonando && _fundido == null &&
        esFinDeCancion(posicion: m.player.state.position, duracion: duracion.value)) {
      _vigilarFin();
      _fijarEstado(EstadoRepro.cargando);
      return;
    }
    // en pausa la barra queda donde de verdad se paro (la posicion va frenada)
    if (!sonando && estado == EstadoRepro.sonando) {
      final exacta = m.player.state.position;
      if (exacta > Duration.zero) posicion.value = exacta;
    }
    _fijarEstado(sonando ? EstadoRepro.sonando : EstadoRepro.pausa);
  }

  /// Se dio por terminada una canción (ver [_alSonar]) y aún no llegó el «terminó» del motor.
  bool _finPendiente = false;

  /// Si el «terminó» no llega (se pausó en los últimos segundos), era una pausa de verdad.
  void _vigilarFin() {
    _finPendiente = true;
    final gen = _gen;
    Timer(const Duration(seconds: 3), () {
      if (_desechado || !_finPendiente || gen != _gen) return;
      _finPendiente = false;
      if (estado == EstadoRepro.cargando && !_activo.player.state.playing) _fijarEstado(EstadoRepro.pausa);
    });
  }

  void _alEsperar(_Motor m, bool esperando) {
    final t = _traspaso;
    if (t != null) {
      // el entrante ya tiene datos: listo para el cambio
      if (identical(m, _activo) && !esperando && m.fuente != null) {
        t['listo'] = true;
        t['listoEn'] ??= DateTime.now();
        final obj = t['objetivo'] as Duration?;
        final s = (t['saliente'] as _Motor).player.state.position;
        if (obj != null && s >= obj - const Duration(milliseconds: 40)) {
          final nuevo = s + const Duration(milliseconds: 800);
          t['objetivo'] = nuevo;
          m.player.seek(nuevo);
        }
      }
      return;
    }
    if (!_esActual(m)) return;
    if (esperando && estado == EstadoRepro.sonando) {
      _fijarEstado(EstadoRepro.cargando);
      _vigilarAtasco(m);
    } else if (!esperando && estado == EstadoRepro.cargando) {
      _atasco?.cancel();
      _atasco = null;
      _fijarEstado(m.player.state.playing ? EstadoRepro.sonando : EstadoRepro.pausa);
    }
  }

  /// Si a mitad de una canción por internet se queda esperando datos demasiado tiempo (la
  /// conexión murió sin avisar), se pide un enlace nuevo y se sigue en el mismo punto.
  Timer? _atasco;
  static const esperaAtasco = Duration(seconds: 18);

  void _vigilarAtasco(_Motor m) {
    _atasco?.cancel();
    final f = m.fuente;
    if (f == null || f.local) return;
    final gen = _gen;
    final pista = actual;
    _atasco = Timer(esperaAtasco, () {
      _atasco = null;
      if (gen != _gen || !identical(pista, actual) || !_esActual(m) || estado != EstadoRepro.cargando) return;
      debugPrint('Caudal: atascada ${esperaAtasco.inSeconds} s esperando datos; se pide otro enlace');
      _alError(m, 'atasco de red');
    });
  }

  void _alTerminar(_Motor m) {
    _finPendiente = false;
    final t = _traspaso;
    if (t != null) {
      if (identical(m, t['saliente'])) _terminarTraspaso(true);
      return;
    }
    if (_fundido != null && identical(m, _fundido!['saliente'])) return;
    if (!_esActual(m) || m.fuente == null) return;
    // Una canción por internet que «termina» mucho antes de su duración no terminó: se cortó la
    // conexión. Se retoma en el mismo punto con un enlace nuevo en vez de saltar a la siguiente.
    if (esCorteDeRed(local: m.fuente!.local, posicion: posicion.value, duracion: duracion.value)) {
      debugPrint('Caudal: la canción se cortó en ${posicion.value} de ${duracion.value}; se retoma');
      _alError(m, 'corte de red antes del final');
      return;
    }
    if (actual != null) unawaited(_retomar.olvidar(_claveRetomar(actual!)).catchError((_) {}));
    if (_apagarAlFinal) {
      _apagarAlFinal = false;
      detener().whenComplete(() => _ponerFactorDormir(1));
      _aviso('Temporizador: música detenida');
      notifyListeners();
      return;
    }
    siguiente(automatico: true);
  }

  void _alError(_Motor m, String e) {
    // la que esperaba para entrar mezclada no abrió: se suelta (y se vuelve a intentar con menos filtros)
    final armado = _armado;
    if (armado != null && identical(m, armado.motor)) {
      debugPrint('Caudal DJ: la siguiente no abrió (${e.length > 120 ? e.substring(0, 120) : e})');
      if (e.toLowerCase().contains('filter')) _culparCadenaDj(m);
      _desarmarDj();
      _planDj = null;
      return;
    }
    if (_traspaso != null && identical(m, _activo)) {
      _terminarTraspaso(false, volverAAudio: true);
      _aviso('No se pudo abrir el video; sigue la canción.');
      return;
    }
    if (!_esActual(m) || m.fuente == null) return;
    debugPrint('mpv: ${e.length > 160 ? '${e.substring(0, 160)}…' : e}');
    final pista = actual;
    // los filtros de voz/tono del karaoke no le valen a este teléfono: se quitan SOLO esos (el
    // ecualizador de siempre sigue) y la canción vuelve a sonar donde iba
    if (e.toLowerCase().contains('filter') && !_sinFiltros && _karaokeSonando && afEnsayo.isNotEmpty) {
      _karaokeSonando = false;
      vozKaraokeFallo = true;
      afEnsayo = '';
      velocidad = _velocidadSinKaraoke;
      _aviso('Este teléfono no puede cambiar la voz ni el tono; la canción sigue normal.');
      unawaited(() async {
        for (final x in [_a, _b]) {
          try {
            await x.player.setProperty('audio-pitch-correction', 'yes');
          } catch (_) {}
        }
        if (pista != null && identical(pista, actual)) {
          await _cargar(pista, inicio: posicion.value, mismo: true,
              pausado: estado == EstadoRepro.pausa, intento: max(1, _guarda.tanda));
        }
      }());
      notifyListeners();
      return;
    }
    // un filtro de sonido que este telefono no tiene: mpv calla el audio.
    // Se quitan los filtros y la misma cancion vuelve a sonar donde iba.
    // Si llevaba la cadena del DJ, primero se quita solo esa (el ecualizador de siempre sigue).
    if (e.toLowerCase().contains('filter') && !_sinFiltros && _culparCadenaDj(m)) {
      unawaited(() async {
        if (pista != null && identical(pista, actual)) {
          await _cargar(pista, inicio: posicion.value, mismo: true,
              pausado: estado == EstadoRepro.pausa, intento: max(1, _guarda.tanda));
        }
      }());
      return;
    }
    if (e.toLowerCase().contains('filter') && !_sinFiltros) {
      _sinFiltros = true;
      unawaited(() async {
        for (final x in [_a, _b]) {
          try {
            await x.player.setProperty('af', '');
          } catch (_) {}
        }
        if (pista != null && identical(pista, actual)) {
          await _cargar(pista, inicio: posicion.value, mismo: true,
              pausado: estado == EstadoRepro.pausa, intento: max(1, _guarda.tanda));
        }
      }());
      return;
    }
    if (e.toLowerCase().contains('filter')) return;
    // Antes un archivo descargado que fallaba se quedaba «cargando» para siempre: ahora pasa
    // por el mismo freno y se reintenta por internet (la recarga va con forzarStream).
    if (pista == null) return;
    _recargar(pista, motivo: e);
  }

  /// La única puerta para volver a abrir la canción que falló (error del motor, atasco, corte):
  /// el freno decide si se reintenta (pidiendo otro enlace, con otro cliente, sin perder el
  /// punto), si se pasa a la siguiente o si se para todo porque está fallando demasiado.
  void _recargar(Json pista, {required String motivo}) {
    final vid = '${pista['video_id'] ?? ''}';
    // un archivo descargado que falla se reintentaría por internet: sin red, a la siguiente
    final sinRedLocal = fuente?.local == true && internet.sinInternet;
    final d = vid.isEmpty || sinRedLocal
        ? const DecisionRecarga(Recarga.saltar)
        : _guarda.decidir(_claveGuarda(pista));
    debugPrint('Caudal: fallo «${motivo.length > 80 ? motivo.substring(0, 80) : motivo}» → $d');
    _atasco?.cancel();
    _atasco = null;
    switch (d.accion) {
      case Recarga.reintentar:
        streams.olvidar(vid);
        // si fallaba la copia adelantada, se tira: el reintento va por internet (forzarStream)
        if (_suenaPrevia) cachePrevia.descartar(vid);
        final gen0 = _gen;
        final inicio0 = posicion.value;
        final pausado0 = estado == EstadoRepro.pausa;
        _fijarEstado(EstadoRepro.cargando);
        Timer(d.espera, () {
          if (gen0 == _gen && identical(pista, actual)) {
            unawaited(_cargar(pista, inicio: inicio0, mismo: true, forzarStream: true,
                pausado: pausado0, intento: d.intento));
          }
        });
      case Recarga.saltar:
        unawaited(_apagar(_activo));
        // una copia adelantada que no abre se tira (la próxima vez, por internet)
        if (_suenaPrevia) cachePrevia.descartar(vid);
        final hayMas = proximas.isNotEmpty || pos + 1 < secuencia.length;
        // si sigue otra, «cargando»: Android no saca a Caudal de primer plano entre las dos
        _fijarEstado(hayMas ? EstadoRepro.cargando : EstadoRepro.parado);
        _aviso('No se pudo reproducir esta canción. Pasamos a la siguiente.');
        final gen = _gen;
        if (hayMas) {
          Timer(const Duration(milliseconds: 1500), () {
            if (gen == _gen) siguiente();
          });
        }
      case Recarga.frenar:
        // muchas recargas en un minuto: algo va mal con la red o con YouTube. Insistir solo
        // gastaría batería y memoria; se para y la persona decide cuándo seguir.
        unawaited(_apagar(_activo));
        _fijarEstado(EstadoRepro.parado);
        _aviso('La conexión está fallando mucho. Se detuvo la música; toca reproducir para seguir.');
    }
  }

  void _fijarEstado(EstadoRepro e) {
    if (e == estado) return;
    estado = e;
    final marca = ++_marcaEstado;
    notifyListeners();
    if (e == EstadoRepro.pausa || e == EstadoRepro.parado) guardarSesion();
    // «cargando» mantiene a Caudal en primer plano y despierto: si se quedara así sin que nada
    // cargue (una búsqueda que se perdió), al rato pasa a pausa y suelta la batería
    if (e == EstadoRepro.cargando) _vigilarCargando(marca, _gen);
  }

  void _vigilarCargando(int marca, int gen) {
    Timer(esperaCargandoMaxima, () {
      if (_desechado || marca != _marcaEstado || estado != EstadoRepro.cargando) return;
      // se está abriendo otra canción, cambiando de motor, suena en la tele o el motor carga de verdad
      if (gen != _gen || _renovando || cast.activo || _activo.player.state.playing || _activo.player.state.buffering) {
        return _vigilarCargando(marca, _gen);
      }
      debugPrint('Caudal: ${esperaCargandoMaxima.inSeconds} s «cargando» sin que nada cargue: pausa');
      _fijarEstado(EstadoRepro.pausa);
    });
  }

  /// Cada cambio de estado (para saber si sigue el mismo «cargando»).
  int _marcaEstado = 0;

  /// Lo más que se espera en «cargando» sin que el motor cargue nada (la radio tiene 40 s de tope,
  /// el enlace 20 s y cada reintento otros tantos).
  static const esperaCargandoMaxima = Duration(seconds: 90);

  // ------------------------------------------------------------ fundido

  /// Tramos ya pedidos para [pista] (la "siguiente" que ahora pasa a sonar).
  List<Tramo> _tramosGuardados(Json pista) {
    final t = _tramosSiguiente;
    return t != null && t.$1 == '${pista['video_id'] ?? ''}' ? t.$2 : [];
  }

  static List<Tramo> _aTramos(List<List<dynamic>> lista) => [
        for (final s in lista)
          if (s.length >= 3) ((s[0] as num).toDouble(), (s[1] as num).toDouble(), '${s[2]}')
      ];

  /// Lee el nivel que mide el filtro `@caudal` de un motor (sin solaparse).
  void _medirNivelDe(_Motor m, void Function(double?) usar) {
    if (Jugador.esWeb || !_midiendo.add(m)) return;
    m.player.getProperty('af-metadata/caudal').then((t) => usar(nivelDeMetadatos(t))).catchError((_) {})
        .whenComplete(() => _midiendo.remove(m));
  }

  /// Pone en un motor el sonido de siempre mas, si se pide, un recorte de graves.
  Future<void> _ponerAf(_Motor m, String graves) async {
    final dj = _afDj(m);
    try {
      await m.player.setProperty('af',
          sumarFiltro(sumarFiltro(sumarFiltro(cadenaFiltros(ganancia: m.gananciaDb), _eq3[m] ?? ''), dj), graves));
    } catch (_) {}
    _anotarCadenaDj(m, dj);
  }

  Future<void> _empezarFundido({double? largo, bool graves = false, PasoMezcla? paso,
      AnalisisRitmo? ritmoSale}) async {
    final sig = _mirarSiguiente();
    if (sig == null) return;
    Fuente? f;
    final local = coleccion.estaDescargada(sig)
        ? (sig['archivo'] as String? ?? coleccion.copiaLocal(sig['video_id'] as String?)?['archivo'] as String?)
        : null;
    final previa = local == null ? _copiaPrevia(sig, usar: true) : null;
    if (local != null) {
      f = Fuente.archivo(local, videoId: '${sig['video_id'] ?? ''}');
    } else if (previa != null) {
      f = Fuente.archivo(previa, videoId: '${sig['video_id'] ?? ''}', previa: true);
    } else if ('${sig['video_id'] ?? ''}'.isNotEmpty) {
      f = streams.enCache('${sig['video_id']}', video: false, calidad: _calidadAudio, codec: _codecVideo);
    }
    if (f == null) {
      // la siguiente aun no tiene enlace: se pide ya para el proximo intento
      final vid = '${sig['video_id'] ?? ''}';
      if (vid.isNotEmpty && _resolviendoSiguiente != vid) {
        _resolviendoSiguiente = vid;
        streams.resolver(vid, video: false, calidad: _calidadAudio, codec: _codecVideo)
            .catchError((_) => Fuente(url: ''));
      }
      return;
    }
    final saliente = _activo;
    final entrante = _otro;
    final objetivoPista = _avanzar();
    if (objetivoPista == null) return;
    _gen++;
    _usaA = identical(entrante, _a);
    final dj = largo != null;
    final tramos = dj ? _tramosGuardados(objetivoPista) : <Tramo>[];
    final durSig = segundosDeDouble(objetivoPista['duracion']);
    // DJ: la siguiente entra donde empieza su musica, sin la intro muda
    final pasoSig = _pasosSet[objetivoPista];
    final ritmoEntra = _ritmoSet['${objetivoPista['clave']}'];
    final inicio = pasoSig != null && paso != null
        ? inicioDeEntrante(pasoSig, dj ? inicioDeMusica(tramos, durSig) : 0.0, ritmoEntra)
        : (dj ? inicioDeMusica(tramos, durSig) : 0.0);
    // el tipo de cambio: en la Mezcla DJ automatica es fundido o cambio de graves
    final tipo = paso?.tipo ?? (graves ? TipoTransicion.graves : TipoTransicion.fundido);
    final usaAf = (tipo == TipoTransicion.graves || tipo == TipoTransicion.filtro) && puedeFiltrar;
    // tempo: la que entra se acerca al tempo de la que sale (hasta 8 %) sin cambiar de tono
    var razon = 1.0;
    if (paso != null && paso.igualarTempo && puedeEstirarTiempo && ritmoSale != null && ritmoEntra != null &&
        ritmoSale.valido && ritmoEntra.valido) {
      razon = razonDeTempo(ritmoSale.bpm, ritmoEntra.bpm);
    }
    final eqEntra = filtroEq3(pasoSig?.eq ?? const [0, 0, 0]);
    _fundido = {'saliente': saliente, 'entrante': entrante, 'inicio': DateTime.now(),
      'dur': largo ?? _crossfade.toDouble(), 'dj': dj,
      'saltos': pasoSig?.entrada != null ? 8 : 0,
      'tipo': tipo, 'curva': paso?.curva ?? CurvaFader.suave, 'usaAf': usaAf, 'razon': razon,
      'nivS': 0, 'nivE': dbGravesCortados};
    _silencioEntrada.reiniciar();
    _silencioFinal.reiniciar();
    // su ganancia (Volumen maximo) antes que sus filtros de entrada, que la usan
    await entrante.prepararSalida(); // suena junto al que sale: nunca dos AudioTrack
    await _prepararGanancia(entrante, f);
    // la que entra empieza ya recortada (sin graves o sin agudos) y con su ecualizador
    _eq3[entrante] = eqEntra;
    if (usaAf) {
      await _ponerAf(entrante, tipo == TipoTransicion.graves
          ? filtroGraves(dbGravesCortados)
          : filtroBarrido(dbGravesCortados, agudos: true));
    } else if (eqEntra.isNotEmpty || (_eq3[saliente] ?? '').isNotEmpty) {
      await _ponerAf(entrante, '');
    }
    await entrante.abrir(f, volumen: 0, velocidad: velocidad * razon,
        inicio: Duration(milliseconds: (inicio * 1000).round()), video: modo == 'video');
    fuente = f;
    actual = objetivoPista;
    _escuchaContada = false;
    _segmentos = [];
    _tramosDj = tramos;
    duracion.value = Duration(seconds: segundosDe(objetivoPista['duracion']));
    posicion.value = Duration.zero;
    _ultimoGuardado = DateTime(2000); // otra canción: la sesión se guarda en cuanto avance
    notifyListeners();
    _pasosFundido = Timer.periodic(const Duration(milliseconds: 50), (_) => _pasoFundido());
    _prepararExtras(_gen);
  }

  void _pasoFundido() {
    final f = _fundido;
    if (f == null) {
      _pasosFundido?.cancel();
      return;
    }
    final t = DateTime.now().difference(f['inicio'] as DateTime).inMilliseconds / 1000.0;
    final avance = min(1.0, t / max(0.2, f['dur'] as double));
    final entrante = f['entrante'] as _Motor;
    if (f['dj'] == true && medirNivel && _filtroNivel && (f['saltos'] as int) < 8) {
      // la siguiente empieza callada (sin tramo en SponsorBlock): se adelanta
      // a saltitos hasta su primer sonido, mientras aun no se oye
      final p = entrante.player.state.position;
      if (p > const Duration(milliseconds: 300) && p < const Duration(seconds: 15) &&
          entrante.player.state.playing && !entrante.player.state.buffering) {
        _medirNivelDe(entrante, (db) {
          if (!identical(_fundido, f) || !_silencioEntrada.medir(db, DateTime.now())) return;
          f['saltos'] = (f['saltos'] as int) + 1;
          _silencioEntrada.reiniciar();
          entrante.player.seek(entrante.player.state.position + const Duration(seconds: 1));
        });
      }
    }
    final saliente = f['saliente'] as _Motor;
    final curva = f['curva'] as CurvaFader;
    // las curvas son de amplitud y el volumen de mpv es cúbico (volumen 50 = amplitud 0,125): sin pasarlas, la
    // curva «suave» de potencia constante hundía ~9 dB el centro del cambio (medido con el libmpv de la PC)
    entrante.fijarVolumen(_salida * factorVolumenDj(ganancia(curva, avance, entrante: true), cubico: !entrante.respaldo));
    saliente.fijarVolumen(_salida * factorVolumenDj(ganancia(curva, avance, entrante: false), cubico: !saliente.respaldo));
    if (f['usaAf'] == true && !_sinFiltros) {
      // graves o barrido de filtro: cada motor, en saltos de 6 dB (no a cada fotograma)
      final graves = f['tipo'] == TipoTransicion.graves;
      final nS = graves ? dbGraves(avance, entrante: false) : dbFiltro(avance, entrante: false);
      final nE = graves ? dbGraves(avance, entrante: true) : dbFiltro(avance, entrante: true);
      if (nS != f['nivS']) {
        f['nivS'] = nS;
        _ponerAf(saliente, graves ? filtroGraves(nS) : filtroBarrido(nS, agudos: false));
      }
      if (nE != f['nivE']) {
        f['nivE'] = nE;
        _ponerAf(entrante, graves ? filtroGraves(nE) : filtroBarrido(nE, agudos: true));
      }
    }
    if (avance >= 1) {
      _eq3.remove(saliente);
      _apagar(saliente).whenComplete(() => _ponerAf(saliente, '').whenComplete(_cambiarMotorLibre));
      _fundido = null;
      _pasosFundido?.cancel();
      _activo.fijarVolumen(_salida);
      final razon = f['razon'] as double;
      if (razon != 1) {
        // el tempo vuelve poco a poco al suyo (en 5 pasos), sin salto
        var k = 0;
        Timer.periodic(const Duration(milliseconds: 500), (tm) {
          k++;
          final r = razon + (1 - razon) * min(1.0, k / 5);
          if (_fundido == null) _activo.player.setRate(velocidad * r);
          if (k >= 5) tm.cancel();
        });
      }
      if (_probando) {
        // era una prueba: unos segundos de la que entra y se pausa
        _probando = false;
        Timer(const Duration(seconds: 8), () {
          if (_pasosSet.isNotEmpty && _fundido == null) pausar();
        });
      }
    }
  }

  void _cortarFundido() {
    final f = _fundido;
    if (f == null) return;
    _eq3.remove(f['saliente'] as _Motor);
    _filtroDj.remove(f['saliente'] as _Motor);
    _estiradoDj.remove(f['saliente'] as _Motor);
    _apagar(f['saliente'] as _Motor).whenComplete(() => _ponerAf(f['saliente'] as _Motor, ''));
    _fundido = null;
    _pasosFundido?.cancel();
    if (f['usaAf'] == true) _ponerAf(f['entrante'] as _Motor, '');
    // la que se queda de una mezcla al compás: sus filtros del DJ, neutros (sin rehacer la cadena)
    if (f['plan'] != null) {
      _mandarDj(f['entrante'] as _Motor, FiltroDj.neutro);
      _tasaDj.remove(f['entrante'] as _Motor);
    }
    if ((f['razon'] as double) != 1) _activo.player.setRate(velocidad);
    _activo.fijarVolumen(_salida);
  }

  // ------------------------------------------------------------ DJ al compás (nucleo/transicion_dj.dart)
  //
  // La que sale sigue en su motor; la siguiente se abre en el otro, en pausa, callada y ya con sus filtros del DJ
  // (la cadena `@dj` se pone ANTES de abrir: durante el cambio solo se mueve con `af-command`, sin cortes). Un
  // momento antes del uno elegido arranca; mientras aún no se oye se coloca en su sitio (saltos) y, ya sonando,
  // solo se le empuja la velocidad para que los golpes caigan juntos. Volumen y filtros siguen el plan a ~30 Hz.
  // El reloj solo corre durante el cambio (y cada 250 ms mientras vuelve a su tempo). Con el motor de respaldo
  // (ExoPlayer, sin filtros) queda un fundido limpio de potencia constante en el mismo punto.

  /// Los filtros del DJ que lleva cada motor y lo que se le mandó de verdad.
  final Map<_Motor, FiltroDj> _filtroDj = {};
  final Map<_Motor, EnvioFiltroDj> _envioDj = {};

  /// Motores con el estirador de tiempo del DJ en su cadena (la que entra cuando se iguala el tempo).
  final Set<_Motor> _estiradoDj = {};

  /// La cadena del DJ que tiene puesta cada motor ('' si ninguna).
  final Map<_Motor, String> _cadenaDjPuesta = {};

  /// Este teléfono no aceptó la cadena del DJ o su estirador: se mezcla sin ellos.
  bool _sinCadenaDj = false, _sinEstiradorDj = false;

  /// Hay un bucle A–B del ensayo puesto: no se mezcla con la siguiente.
  bool _bucleEnsayo = false;

  /// La última posición que dio cada motor y cuándo (en el reloj del DJ), y la velocidad que lleva.
  final Map<_Motor, (Duration, int)> _marcaPos = {};
  final Map<_Motor, double> _tasaDj = {};
  final Stopwatch _relojDj = Stopwatch()..start();

  _ArmadoDj? _armado;
  bool _armando = false;
  PlanTransicion? _planDj;
  String _claveDj = '';
  Timer? _regresoDj;

  // «Plantilla para el próximo cambio» (nucleo/set_dj.dart): vale solo para la siguiente que había al elegirla
  String? _plantillaDj;
  Json? _plantillaParaDj;
  // los cambios que guardaste en el Mezclador: el DJ en vivo los repite en parejas parecidas
  List<set_dj.CambioGrabado>? _grabadasDj;
  final Map<Json, List<int>> _eqGrabadaDj = Map.identity();
  String _notaDj = '';

  /// La plantilla elegida para el próximo cambio (null: la elige el DJ).
  String? get plantillaDj => identical(_plantillaParaDj, _mirarSiguiente()) ? _plantillaDj : null;

  /// Elige cómo será el próximo cambio del DJ en vivo («Subida de fiesta», «Corte seco»…; null: lo elige solo).
  void fijarPlantillaDj(String? clave) {
    final pl = set_dj.plantillaDj(clave);
    final sig = _mirarSiguiente();
    _plantillaDj = pl?.clave;
    _plantillaParaDj = pl == null ? null : sig;
    _planDj = null;
    _claveDj = '';
    if (_armado != null && _fundido == null) _desarmarDj(); // se vuelve a preparar con la plantilla
    notifyListeners();
    if (pl == null) {
      _aviso('El próximo cambio lo elige el DJ');
    } else {
      _aviso(sig == null
          ? 'Aún no hay siguiente en la cola: la plantilla «${pl.nombre}» no tiene a quién aplicarse'
          : 'El próximo cambio será «${pl.nombre}»');
    }
  }

  /// Vuelve a leer los cambios guardados (tras guardar o borrar uno).
  Future<void> olvidarGrabadasDj() async {
    _grabadasDj = null;
    _planDj = null;
    _claveDj = '';
    await _cargarGrabadasDj();
  }

  Future<void> _cargarGrabadasDj() async {
    try {
      _grabadasDj = await set_dj.CambiosGrabados.leer(coleccion);
    } catch (_) {
      _grabadasDj = const [];
    }
  }

  late final AnalizadorRitmo _analizadorDj = AnalizadorRitmo(coleccion);

  /// El DJ en vivo: qué se analiza por adelantado y qué se le dice a la persona.
  late final DjEnVivo djVivo = DjEnVivo(
    leer: (c) => _ritmoSet[c] ?? _analizadorDj.de(c),
    analizar: (c, o, d) => _analizadorDj.analizar(c, o, duracion: d),
    origen: _origenDj,
  );

  /// ¿Suena la cola como un set? (no en la web: allí el volumen no se puede tocar con precisión)
  bool get djEnVivo => !Jugador.esWeb && ajustes.sino('dj_en_vivo') && !modoEstudio;

  Future<void> ponerDjEnVivo(bool v) async {
    await ajustes.poner('dj_en_vivo', v);
    if (!v) {
      _desarmarDj();
      _planDj = null;
      _claveDj = '';
    } else {
      await _analizadorDj.cargar();
      await _cargarGrabadasDj();
    }
    djVivo.encender(djEnVivo);
    _alCambiarColaDj();
    await aplicarSonido(); // pone (o quita) la cadena del DJ en los dos motores
  }

  bool get _djEnUso => djEnVivo || _pasosSet.isNotEmpty;

  /// La cadena del DJ para un motor ('' si no toca).
  String _afDj(_Motor m) {
    if (Jugador.esWeb || m.respaldo || _sinFiltros || afEnsayo.isNotEmpty || !_djEnUso) return '';
    final estirar = _estiradoDj.contains(m) && !_sinEstiradorDj && puedeEstirarTiempo;
    if (_sinCadenaDj) return estirar ? '@djtempo:$estiradorDj' : '';
    return cadenaDj(_filtroDj[m] ?? FiltroDj.neutro, estirar);
  }

  /// Apunta la cadena del DJ que se le acaba de poner a un motor (las órdenes se comparan con ella).
  void _anotarCadenaDj(_Motor m, String dj) {
    _cadenaDjPuesta[m] = dj;
    if (dj.contains('@$etiquetaDj:')) {
      _envioDj[m] = EnvioFiltroDj(_filtroDj[m] ?? FiltroDj.neutro);
    } else {
      _envioDj.remove(m);
    }
  }

  /// Mueve los filtros del DJ de un motor con `af-command` (solo las bandas que cambian; no corta el sonido).
  void _mandarDj(_Motor m, FiltroDj f) {
    _filtroDj[m] = f;
    final env = _envioDj[m];
    if (env == null) return;
    for (final (orden, valor, filtro) in env.ordenes(f)) {
      unawaited(m.player.command(['af-command', etiquetaDj, orden, valor, filtro]).catchError((_) {}));
    }
  }

  /// Un filtro falló en [m]: si llevaba algo del DJ se apaga eso (primero el estirador, luego la cadena) y se
  /// devuelve true; el resto del sonido sigue como estaba.
  bool _culparCadenaDj(_Motor m) {
    final puesta = _cadenaDjPuesta[m] ?? '';
    if (puesta.contains('@djtempo:') && !_sinEstiradorDj) {
      _sinEstiradorDj = true;
      debugPrint('Caudal DJ: este motor no acepta el estirador propio; se iguala el tempo sin él');
      return true;
    }
    if (puesta.contains('@$etiquetaDj:') && !_sinCadenaDj) {
      _sinCadenaDj = true;
      debugPrint('Caudal DJ: este motor no acepta los filtros del DJ; se mezcla solo con el volumen');
      return true;
    }
    return false;
  }

  /// Dónde va un motor AHORA (segundos de su canción): la última posición que dio más lo que ha corrido desde
  /// entonces a su velocidad (los avisos de posición llegan a saltos).
  double _posDj(_Motor m) {
    final marca = _marcaPos[m];
    if (marca == null) return m.player.state.position.inMicroseconds / 1e6;
    final base = marca.$1.inMicroseconds / 1e6;
    if (!m.player.state.playing || m.player.state.buffering) return base;
    final dt = (_relojDj.elapsedMicroseconds - marca.$2) / 1e6;
    return base + min(dt, 0.5) * (_tasaDj[m] ?? velocidad);
  }

  void _ponerTasaDj(_Motor m, double tasa) {
    _marcaPos[m] = (Duration(microseconds: (_posDj(m) * 1e6).round()), _relojDj.elapsedMicroseconds);
    _tasaDj[m] = tasa;
    unawaited(m.player.setRate(tasa).catchError((_) {}));
  }

  /// Lo que viene en la cola, en orden (la primera es la siguiente de verdad).
  List<Json> _proximasDj() {
    final sig = _mirarSiguiente();
    if (sig == null || identical(sig, actual)) return const [];
    return [
      sig,
      ...[...proximas, ...secuencia.skip(pos + 1)].where((p) => !identical(p, sig)).take(max(0, djVivo.adelante - 1)),
    ];
  }

  /// La cola cambió (saltar, reordenar, añadir, quitar, otra canción): si la que estaba lista para entrar ya no
  /// es la siguiente se suelta, y el DJ en vivo vuelve a ordenar lo que analiza.
  void _alCambiarColaDj() {
    if (Jugador.esWeb) return;
    final armado = _armado;
    if (armado != null && !identical(armado.pista, _mirarSiguiente()) && _fundido?['plan'] == null) {
      _desarmarDj();
      _planDj = null;
    }
    // la plantilla era para otra siguiente (se cambió la cola o ya sonó el cambio): se olvida
    if (_plantillaDj != null && !identical(_plantillaParaDj, _mirarSiguiente())) {
      _plantillaDj = null;
      _plantillaParaDj = null;
    }
    if (djVivo.activo) djVivo.alCambiarCola(actual, _proximasDj());
  }

  /// De dónde escuchar una canción para analizarla: su archivo, o su enlace (con datos, en calidad de ahorro).
  Future<String?> _origenDj(Json p) async {
    String? local;
    final archivo = p['archivo'] as String?;
    if (archivo != null && archivo.isNotEmpty && coleccion.estaDescargada(p)) local = archivo;
    local ??= coleccion.copiaLocal(p['video_id'] as String?)?['archivo'] as String?;
    local ??= _copiaPrevia(p); // la adelantada con wifi: se analiza sin gastar datos
    if (local != null && local.isNotEmpty) return local;
    final vid = '${p['video_id'] ?? ''}';
    final directa = '${p['url_directa'] ?? ''}';
    if (vid.isEmpty) return directa.startsWith('http') ? directa : null;
    if (internet.sinInternet) return null;
    try {
      final f = await streams
          .resolver(vid, video: false, calidad: _calidadAudio, codec: _codecVideo)
          .timeout(const Duration(seconds: 20));
      final u = f.audioUrl ?? f.url;
      return u.isEmpty ? null : u;
    } catch (_) {
      return null;
    }
  }

  PlanTransicion _planearDj(AnalisisRitmo? rs, AnalisisRitmo? re, double seg, double dur, PasoMezcla? paso, Json sig) {
    final respaldo = _otro.respaldo || _activo.respaldo;
    // fuera de un set del Mezclador: primero la plantilla elegida para esta siguiente, si no un cambio guardado
    // que se parezca a esta pareja (tempo, tono y energía)
    var tipo = paso?.tipo;
    var segundos = paso?.fundidoEfectivo;
    var tempo = paso?.igualarTempo ?? true;
    int? compases;
    _notaDj = '';
    _eqGrabadaDj.remove(sig);
    if (paso == null) {
      final pl = set_dj.plantillaDj(identical(_plantillaParaDj, sig) ? _plantillaDj : null);
      if (pl != null) {
        tipo = pl.tipo;
        compases = pl.compases > 0 ? pl.compases : null;
        tempo = pl.tempo;
        _notaDj = ' Con tu plantilla «${pl.nombre}».';
      } else if (djVivo.activo) {
        if (_grabadasDj == null) unawaited(_cargarGrabadasDj());
        final g = set_dj.CambiosGrabados.buscar(_grabadasDj ?? const [], rs, re);
        if (g != null) {
          tipo = g.tipo;
          segundos = g.segundos;
          tempo = g.tempo;
          if (g.compases > 0) compases = g.compases;
          if (g.eq.any((x) => x != 0)) _eqGrabadaDj[sig] = g.eq;
          _notaDj = ' Como tu cambio guardado ${g.nombre}.';
        }
      }
    }
    return planificarTransicion(
      sale: rs,
      entra: re,
      duracionSale: finDeMusica(_tramosDj, dur),
      duracionEntra: segundosDeDouble(sig['duracion']),
      // lo que tarda en abrir la otra, con margen
      desde: seg + 4 + _estCarga,
      puedeEstirar: puedeEstirarTiempo && !respaldo && tempo,
      puedeFiltrar: puedeFiltrar && !respaldo && !_sinCadenaDj,
      tipo: tipo,
      segundos: segundos,
      compasesPlantilla: compases,
      salida: paso?.salida,
      entrada: _pasosSet[sig]?.entrada,
    );
  }

  /// Desde [_alPosicion]: planea, prepara y arranca el cambio al compás. Devuelve false si no le toca (un set sin
  /// el ritmo de las dos: va el cambio de siempre).
  bool _mezclarAlCompas(double seg, double dur, {PasoMezcla? paso}) {
    if (Jugador.esWeb || afEnsayo.isNotEmpty || _bucleEnsayo || _probando) return false;
    final sig = _mirarSiguiente();
    if (sig == null || identical(sig, actual)) return false;
    final rs = djVivo.ritmo(actual), re = djVivo.ritmo(sig);
    if (paso != null && (RejillaDj.de(rs) == null || RejillaDj.de(re) == null)) return false;
    final armado = _armado;
    var plan = armado?.plan ?? _planDj;
    final clave = '${identityHashCode(actual)}|${identityHashCode(sig)}|${identityHashCode(rs)}|'
        '${identityHashCode(re)}|$_sinEstiradorDj|$_sinCadenaDj|${_otro.respaldo}';
    if (armado == null && (plan == null || clave != _claveDj || seg > plan.arranqueSale - 2)) {
      plan = _planearDj(rs, re, seg, dur, paso, sig);
      _planDj = plan;
      _claveDj = clave;
      if (djVivo.activo) djVivo.ponerPlan(plan, sig, nota: _notaDj);
    }
    if (armado == null) {
      if (seg >= plan!.arranqueSale - (6 + _estCarga)) unawaited(_armarDj(plan, sig));
      return true;
    }
    if (seg > armado.plan.arranqueSale + 0.3) {
      // tarde (aún no abrió, o adelantaste la canción): otro punto más adelante con la misma, ya abierta
      final nuevo = _planearDj(rs, re, seg, dur, paso, sig);
      armado
        ..plan = nuevo
        ..colocado = false;
      _planDj = nuevo;
      if (djVivo.activo) djVivo.ponerPlan(nuevo, sig, nota: _notaDj);
      return true;
    }
    if (!armado.cargado) return true;
    if (!armado.colocado) {
      // en su sitio exacto antes de arrancar (mpv abre desde el principio si el punto cae en el primer segundo)
      armado.colocado = true;
      unawaited(armado.motor.player.seek(Duration(microseconds: (armado.plan.arranqueEntra * 1e6).round())));
      return true;
    }
    if (seg >= armado.plan.arranqueSale) _arrancarMezclaDj(armado);
    return true;
  }

  /// Abre la siguiente en el otro motor: en pausa, callada, con su ganancia, su ecualizador y sus filtros del DJ.
  Future<void> _armarDj(PlanTransicion plan, Json sig) async {
    if (_armando || _armado != null) return;
    _armando = true;
    final m = _otro;
    try {
      Fuente? f;
      final vid = '${sig['video_id'] ?? ''}';
      final local = coleccion.estaDescargada(sig)
          ? (sig['archivo'] as String? ?? coleccion.copiaLocal(sig['video_id'] as String?)?['archivo'] as String?)
          : null;
      final directa = '${sig['url_directa'] ?? ''}';
      final previa = local == null ? _copiaPrevia(sig, usar: true) : null;
      if (local != null) {
        f = Fuente.archivo(local, videoId: vid);
      } else if (previa != null) {
        f = Fuente.archivo(previa, videoId: vid, previa: true);
      } else if (vid.isNotEmpty) {
        f = streams.enCache(vid, video: false, calidad: _calidadAudio, codec: _codecVideo);
        if (f == null && _resolviendoSiguiente != vid) {
          // aún sin enlace: se pide ya y se arma en el próximo aviso
          _resolviendoSiguiente = vid;
          unawaited(streams.resolver(vid, video: false, calidad: _calidadAudio, codec: _codecVideo)
              .then((_) {}, onError: (_) {}));
        }
      } else if (directa.startsWith('http')) {
        f = Fuente.archivo(directa);
      }
      if (f == null || identical(m, _activo) || _fundido != null || _traspaso != null) return;
      final gen = _gen;
      await m.prepararSalida(); // suena junto al que sale: nunca dos AudioTrack
      await _prepararGanancia(m, f);
      _eq3[m] = filtroEq3(_pasosSet[sig]?.eq ?? _eqGrabadaDj[sig] ?? const [0, 0, 0]);
      _filtroDj[m] = plan.punto(0).entra;
      plan.estira ? _estiradoDj.add(m) : _estiradoDj.remove(m);
      // la que sale, con su cadena del DJ si aún no la tenía (p. ej. el DJ en vivo se encendió a media canción)
      if ((_cadenaDjPuesta[_activo] ?? '') != _afDj(_activo)) await _ponerAf(_activo, '');
      await _ponerAf(m, '');
      if (gen != _gen || !identical(_mirarSiguiente(), sig) || _fundido != null) {
        _filtroDj.remove(m);
        _estiradoDj.remove(m);
        return;
      }
      final tasa = velocidad * plan.razonEn(plan.arranqueSale);
      _tasaDj[m] = tasa;
      _armado = _ArmadoDj(m, sig, f, plan);
      await m.abrir(f, pausado: true, volumen: 0, velocidad: tasa, video: false,
          inicio: Duration(microseconds: (plan.arranqueEntra * 1e6).round()));
    } catch (e) {
      debugPrint('Caudal DJ: no se pudo preparar la siguiente ($e)');
      _desarmarDj();
    } finally {
      _armando = false;
    }
  }

  /// Suelta la que esperaba para entrar (si no está sonando ya).
  void _desarmarDj() {
    final a = _armado;
    _armado = null;
    if (a == null) return;
    final m = a.motor;
    if (identical(m, _activo) || identical(m, _fundido?['entrante'])) return;
    _filtroDj.remove(m);
    _estiradoDj.remove(m);
    _tasaDj.remove(m);
    _eq3.remove(m);
    unawaited(m.detener().then((_) {}, onError: (_) {}));
  }

  /// Todo lo del DJ de los motores viejos, olvidado (al cambiar los motores por otros).
  void _olvidarDj() {
    _filtroDj.clear();
    _envioDj.clear();
    _estiradoDj.clear();
    _cadenaDjPuesta.clear();
    _marcaPos.clear();
    _tasaDj.clear();
    _planDj = null;
    _claveDj = '';
    _regresoDj?.cancel();
  }

  void _arrancarMezclaDj(_ArmadoDj a) {
    if (!identical(_mirarSiguiente(), a.pista) || _fundido != null || _traspaso != null) {
      _desarmarDj();
      return;
    }
    final saliente = _activo, entrante = a.motor;
    final objetivo = _avanzar();
    if (!identical(objetivo, a.pista)) {
      _desarmarDj();
      return;
    }
    final plan = a.plan;
    _armado = null;
    _planDj = null;
    _gen++;
    _usaA = identical(entrante, _a);
    _regresoDj?.cancel();
    _tasaDj.remove(saliente); // la que sale sigue a su velocidad de siempre
    _marcaPos[entrante] = (Duration(microseconds: (plan.arranqueEntra * 1e6).round()), _relojDj.elapsedMicroseconds);
    unawaited(entrante.player.play());
    _fundido = {
      'saliente': saliente, 'entrante': entrante, 'inicio': DateTime.now(),
      'dur': max(0.2, plan.hasta - plan.arranqueSale), 'dj': true, 'saltos': 8, 'tipo': plan.tipo,
      'curva': CurvaFader.suave, 'usaAf': false, 'razon': plan.razon, 'plan': plan,
      'corrector': CorrectorFase(plan, puedeAjustarTempo: plan.estira),
      'tasa': _tasaDj[entrante] ?? velocidad, 'volS': -1.0, 'volE': -1.0,
    };
    fuente = a.fuente;
    actual = objetivo;
    _escuchaContada = false;
    _segmentos = [];
    _tramosDj = _tramosGuardados(objetivo!);
    duracion.value = Duration(seconds: segundosDe(objetivo['duracion']));
    posicion.value = Duration(microseconds: (plan.arranqueEntra * 1e6).round());
    debugPrint('Caudal DJ: $plan');
    notifyListeners();
    _pasosFundido?.cancel();
    _pasosFundido = Timer.periodic(const Duration(milliseconds: 33), (_) => _pasoMezclaDj());
    _prepararExtras(_gen);
  }

  /// Un paso (~30 por segundo) del cambio al compás: volúmenes, filtros y fase de la que entra.
  void _pasoMezclaDj() {
    final f = _fundido;
    final plan = f?['plan'] as PlanTransicion?;
    if (f == null || plan == null) {
      _pasosFundido?.cancel();
      return;
    }
    final sal = f['saliente'] as _Motor, ent = f['entrante'] as _Motor;
    if (sal.fuente == null) return _terminarMezclaDj(f, plan);
    if (!ent.player.state.playing) return; // en pausa no corre nada
    final posS = _posDj(sal);
    final a = plan.avance(posS).clamp(0.0, 1.0);
    final pt = plan.punto(a);
    // el volumen solo si cambió (cada orden cruza al motor)
    final vE = _salida * factorVolumenDj(pt.ampEntra, cubico: !ent.respaldo);
    final vS = _salida * factorVolumenDj(pt.ampSale, cubico: !sal.respaldo);
    if ((vE - (f['volE'] as double)).abs() > 0.05) {
      f['volE'] = vE;
      unawaited(ent.fijarVolumen(vE));
    }
    if ((vS - (f['volS'] as double)).abs() > 0.05) {
      f['volS'] = vS;
      unawaited(sal.fijarVolumen(vS));
    }
    if (plan.filtros) {
      _mandarDj(sal, pt.sale);
      _mandarDj(ent, pt.entra);
    }
    if (plan.alineado && sal.player.state.playing && !ent.player.state.buffering) {
      final c = f['corrector'] as CorrectorFase;
      final acc = c.corregir(posSale: posS, posEntra: _posDj(ent), volEntra: pt.volEntra);
      final irA = acc.irA;
      if (irA != null) unawaited(ent.player.seek(Duration(microseconds: (irA * 1e6).round())));
      final tasa = velocidad * acc.razon;
      if ((tasa - (f['tasa'] as double)).abs() > 0.0004) {
        f['tasa'] = tasa;
        _ponerTasaDj(ent, tasa);
      }
    }
    if (a >= 1 || posS >= plan.hasta) _terminarMezclaDj(f, plan);
  }

  void _terminarMezclaDj(Map<String, dynamic> f, PlanTransicion plan) {
    final sal = f['saliente'] as _Motor, ent = f['entrante'] as _Motor;
    final c = f['corrector'] as CorrectorFase;
    debugPrint('Caudal DJ: cambio hecho (${plan.tipo.name}); desfase máximo ya sonando '
        '${(c.maxErrorAudible * 1000).toStringAsFixed(1)} ms, ${c.saltos} saltos');
    _eq3.remove(sal);
    _filtroDj.remove(sal);
    _estiradoDj.remove(sal);
    _tasaDj.remove(sal);
    _apagar(sal).whenComplete(() => _ponerAf(sal, ''));
    _fundido = null;
    _pasosFundido?.cancel();
    _mandarDj(ent, FiltroDj.neutro);
    _activo.fijarVolumen(_salida);
    final r0 = (f['tasa'] as double) / velocidad;
    if ((r0 - 1).abs() > 0.0005) _volverAlTempoDj(ent, r0, plan.regreso);
  }

  /// La que entró vuelve a su tempo poco a poco (curva de coseno, sin saltos de velocidad que se noten).
  void _volverAlTempoDj(_Motor m, double r0, double segundos) {
    _regresoDj?.cancel();
    final largo = max(2.0, segundos);
    final t0 = _relojDj.elapsedMicroseconds;
    _regresoDj = Timer.periodic(const Duration(milliseconds: 250), (tm) {
      if (_fundido != null || !identical(m, _activo) || m.fuente == null) {
        tm.cancel();
        return;
      }
      final x = min(1.0, (_relojDj.elapsedMicroseconds - t0) / 1e6 / largo);
      _ponerTasaDj(m, velocidad * (1 + (r0 - 1) * 0.5 * (1 + cos(pi * x))));
      if (x >= 1) {
        tm.cancel();
        _tasaDj.remove(m);
      }
    });
  }

  // ------------------------------------------------------------ temporizador

  void programarApagado({int? minutos, bool alTerminar = false}) {
    _apagarAlFinal = alTerminar;
    _apagarEn = minutos == null ? null : DateTime.now().add(Duration(minutes: minutos));
    _ponerFactorDormir(1);
    // el reloj del temporizador solo corre mientras hay uno puesto
    if (_apagarEn != null || _apagarAlFinal) {
      _relojApagado ??= Timer.periodic(const Duration(milliseconds: 500), (_) => _ticApagado());
    } else {
      _relojApagado?.cancel();
      _relojApagado = null;
    }
    if (minutos != null) {
      _aviso('La música se detendrá en $minutos min');
    } else if (alTerminar) {
      _aviso('La música se detendrá al terminar esta canción');
    } else {
      _aviso('Temporizador desactivado');
    }
    notifyListeners();
  }

  /// null = sin temporizador, -1 = al terminar la cancion, si no segundos.
  int? get restanteApagado {
    if (_apagarAlFinal) return -1;
    if (_apagarEn == null) return null;
    return max(0, _apagarEn!.difference(DateTime.now()).inSeconds);
  }

  /// Segundos que faltan para que el temporizador apague (null = no hay).
  double? get _faltaParaDormir {
    if (_apagarEn != null) return _apagarEn!.difference(DateTime.now()).inMilliseconds / 1000.0;
    if (_apagarAlFinal && duracion.value > Duration.zero) {
      return (duracion.value - posicion.value).inMilliseconds / 1000.0;
    }
    return null;
  }

  /// Pone el volumen que toca segun el temporizador para dormir.
  void _ponerFactorDormir(double factor) {
    if (factor == _factorDormir) return;
    _factorDormir = factor;
    if (_fundido == null && _traspaso == null && _activo.fuente != null) {
      _activo.fijarVolumen(_salida);
    }
  }

  bool _pausandoParaDormir = false;

  void _ticApagado() {
    if (_pausandoParaDormir) return;
    if (_apagarEn == null && !_apagarAlFinal && _factorDormir == 1) {
      _relojApagado?.cancel();
      _relojApagado = null;
      return;
    }
    // los ultimos 30 s el volumen baja poco a poco en vez de cortar de golpe
    _ponerFactorDormir(ajustes.sino('apagado_suave') ? factorApagado(_faltaParaDormir) : 1);
    if (_apagarEn != null && DateTime.now().isAfter(_apagarEn!)) {
      _apagarEn = null;
      // ya callada: se pausa y se devuelve el volumen para cuando vuelva a sonar
      _pausandoParaDormir = true;
      pausar().whenComplete(() {
        _pausandoParaDormir = false;
        _ponerFactorDormir(1);
      });
      _aviso('Temporizador: música en pausa. ¡Buenas noches!');
      notifyListeners();
    }
  }

  // ------------------------------------------------------------ sesion

  /// Huella de la cola guardada la ultima vez: si no cambio, solo se guarda la
  /// posicion (antes se reescribia la cola entera cada 15 s).
  int? _colaGuardada;

  Future<void> guardarSesion() async {
    _ultimoGuardado = DateTime.now();
    if (actual == null) return;
    unawaited(_guardarRetomar());
    final cola = Object.hashAll([
      pos, '${contexto?['tipo']}|${contexto?['id']}', '${actual!['clave']}',
      for (final p in secuencia) '${p['clave']}|${p['_auto'] == true}',
      '|',
      for (final p in proximas) p['clave'],
    ]);
    final donde = _posicionParaGuardar;
    if (cola == _colaGuardada) {
      await coleccion.guardarEstado('sesion_posicion',
          {'clave': '${actual!['clave']}', 'posicion': donde.inMilliseconds});
      return;
    }
    _colaGuardada = cola;
    Json limpia(Json p) => {for (final e in p.entries) if (!e.key.startsWith('_') || e.key == '_auto') e.key: e.value};
    final ini = max(0, pos - 30);
    await coleccion.guardarEstado('sesion_posicion', null);
    await coleccion.guardarEstado('sesion', {
      'secuencia': [for (final p in secuencia.sublist(ini, min(secuencia.length, pos + 120))) limpia(p)],
      'pos': pos - ini,
      'proximas': [for (final p in proximas.take(100)) limpia(p)],
      'contexto': contexto,
      'posicion': donde.inMilliseconds,
    });
  }

  /// Dónde va de verdad: la posición publicada va frenada (cada 1 s en segundo plano); la del
  /// motor es la exacta. En un fundido o traspaso, la publicada (es la de la canción nueva).
  Duration get _posicionParaGuardar {
    if (!kIsWeb && estado == EstadoRepro.sonando && _traspaso == null && _fundido == null && !cast.activo) {
      try {
        final p = _activo.player.state.position;
        if (p > Duration.zero) return p;
      } catch (_) {}
    }
    return posicion.value;
  }

  Future<bool> restaurarSesion() async {
    final d = await coleccion.estado('sesion');
    if (d is! Map || (d['secuencia'] as List?)?.isEmpty != false) return false;
    secuencia = [for (final p in d['secuencia'] as List) Map<String, dynamic>.from(p as Map)];
    original = List.of(secuencia);
    pos = ((d['pos'] as num?)?.toInt() ?? 0).clamp(0, secuencia.length - 1);
    proximas = [for (final p in (d['proximas'] as List? ?? [])) Map<String, dynamic>.from(p as Map)];
    contexto = d['contexto'] == null ? null : Map<String, dynamic>.from(d['contexto'] as Map);
    actual = secuencia[pos];
    var ms = (d['posicion'] as num?)?.toInt() ?? 0;
    // la posicion guardada aparte (cuando la cola no habia cambiado)
    try {
      final suelta = await coleccion.estado('sesion_posicion');
      if (suelta is Map && suelta['clave'] == '${actual!['clave']}' && suelta['posicion'] is num) {
        ms = (suelta['posicion'] as num).toInt();
      }
    } catch (_) {}
    posicion.value = Duration(milliseconds: ms);
    duracion.value = Duration(seconds: segundosDe(actual!['duracion']));
    estado = EstadoRepro.parado;
    notifyListeners();
    return true;
  }

  void _aviso(String t) => _avisos.add(t);

  bool _desechado = false;

  @override
  Future<void> dispose() async {
    _desechado = true;
    ajustes.removeListener(_alCambiarAjustes);
    VidaApp.primerPlano.removeListener(_alCambiarPrimerPlano);
    if (!kIsWeb) cachePrevia.cerrar();
    _relojApagado?.cancel();
    _pasosFundido?.cancel();
    _regresoDj?.cancel();
    _revivir?.cancel();
    _relojVigia?.cancel();
    await guardarSesion();
    await _a.cerrar();
    await _b.cerrar();
    super.dispose();
  }
}

/// ¿Está [posicion] en el final de la canción? (lo que queda cabe en el último aviso del motor)
@visibleForTesting
bool esFinDeCancion({required Duration posicion, required Duration duracion}) =>
    duracion > const Duration(seconds: 5) && duracion - posicion <= const Duration(milliseconds: 1500);

/// La calidad del sonido por internet: con wifi la normal; con datos la de datos, o la más ligera
/// si está puesto el ahorro (nucleo/ahorro.dart).
@visibleForTesting
String calidadAudioPara({required bool conDatos, required bool ahorro, required String wifi, required String datos}) =>
    !conDatos ? wifi : (ahorro ? 'ahorro' : datos);

/// Cada cuánto se guarda la sesión mientras suena. En segundo plano más a menudo: es cuando Android
/// puede cerrar Caudal sin avisar, y así al volver se retoma a pocos segundos de donde iba.
@visibleForTesting
Duration cadaGuardarSesion({required bool fondo}) =>
    fondo ? const Duration(seconds: 8) : const Duration(seconds: 20);

/// Si una canción que suena por internet acabó antes de tiempo (corte de conexión, no un final de
/// verdad): le faltaban más de 8 s y más del 3 % de su duración.
@visibleForTesting
bool esCorteDeRed({required bool local, required Duration posicion, required Duration duracion}) {
  if (local || duracion < const Duration(seconds: 30) || posicion <= Duration.zero) return false;
  final falta = duracion - posicion;
  return falta > const Duration(seconds: 8) && falta.inMilliseconds > duracion.inMilliseconds * 0.03;
}

/// La siguiente, abierta en el otro motor y lista para entrar al compás (ver [Reproductor._armarDj]).
class _ArmadoDj {
  _ArmadoDj(this.motor, this.pista, this.fuente, this.plan);

  final _Motor motor;
  final Json pista;
  final Fuente fuente;
  PlanTransicion plan;

  /// Ya sabe su duración (abrió de verdad).
  bool cargado = false;

  /// Ya se colocó en su punto de arranque.
  bool colocado = false;
}
