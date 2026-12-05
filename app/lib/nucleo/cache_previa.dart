// Descarga previa con wifi: mientras suena algo y hay wifi, se bajan en segundo plano las próximas
// canciones de la cola (3) a una carpeta temporal con tope (300 MB por defecto; se borra primero lo
// que hace más que no suena). Si luego pasas a datos o la señal es mala, esas canciones suenan desde
// el teléfono: sin cortes y sin gastar datos.
//
// - No es «Descargados»: nada de esto entra en la biblioteca ni se ve en la lista de descargas; la
//   carpeta es la caché de la app (el sistema la puede vaciar si le falta espacio).
// - Solo con wifi (nunca con datos) y una a una, después de que la canción que suena ya arrancó.
// - Si YouTube frena la conexión («no eres un bot», 429...) se para todo un rato; si una canción
//   falla por otra cosa, esa no se vuelve a intentar en media hora. Nunca en bucle.
// - Se guarda la pista de sonido tal cual la sirve YouTube (opus/webm o m4a): mpv y ExoPlayer la
//   abren sin convertir nada.
//
// El reproductor la usa como a las descargadas (Reproductor._copiaPrevia).

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'bloqueo_youtube.dart';
import 'motor_local.dart';
import 'red.dart';
import 'streams.dart';

/// Cuántas de las próximas se tienen listas.
const cuantasPrevias = 3;

/// Tope por defecto (MB) y los que se ofrecen en Ajustes.
const topePrevioMb = 300;
const topesPreviosMb = [150, 300, 600, 1000];

/// Una pista más grande que esto no se adelanta (sets y mixes de horas): no cabría con las demás.
const maximoPorPistaBytes = 80 << 20;

/// Un archivo de la caché previa.
class ArchivoPrevio {
  ArchivoPrevio(this.videoId, this.ruta, this.bytes, this.usado);
  final String videoId;
  final String ruta;
  final int bytes;
  DateTime usado;
}

/// ¿Se puede bajar ahora? Ajuste encendido, con wifi (nunca con datos) y con red.
bool puedeBajarPrevia({required bool activa, required bool conDatos, required bool sinRed}) =>
    activa && !conDatos && !sinRed;

/// Qué bajar, en orden: las primeras [cuantas] de [proximas] que no estén ya, ni se estén evitando.
List<String> elegirPrevias(List<String> proximas,
    {required Set<String> yaEstan, Set<String> evitar = const {}, int cuantas = cuantasPrevias}) {
  final salida = <String>[];
  for (final v in proximas.take(cuantas)) {
    if (v.isEmpty || yaEstan.contains(v) || evitar.contains(v) || salida.contains(v)) continue;
    salida.add(v);
  }
  return salida;
}

/// Lo que hay que borrar para que todo quepa en [topeBytes] (y quede sitio para [hueco] bytes más):
/// lo que hace más que no suena primero, nunca lo de [proteger] (lo que suena y lo que viene).
List<ArchivoPrevio> sobrantesPrevia(List<ArchivoPrevio> archivos, int topeBytes,
    {Set<String> proteger = const {}, int hueco = 0}) {
  var total = archivos.fold<int>(0, (s, a) => s + a.bytes) + hueco;
  if (total <= topeBytes) return const [];
  final orden = [for (final a in archivos) if (!proteger.contains(a.videoId)) a]
    ..sort((a, b) => a.usado.compareTo(b.usado));
  final fuera = <ArchivoPrevio>[];
  for (final a in orden) {
    if (total <= topeBytes) break;
    fuera.add(a);
    total -= a.bytes;
  }
  return fuera;
}

/// Lo que devuelve quien baja: el sonido por trozos, su extensión y lo que ocupa (0 si no se sabe).
typedef PistaPrevia = ({Stream<List<int>> datos, String extension, int bytes});

class CachePrevia {
  CachePrevia({
    required this._activa,
    required this._topeMb,
    this._motor,
    String Function()? calidad,
    Future<PistaPrevia> Function(String videoId)? bajar,
    Future<Directory> Function()? carpeta,
    bool Function()? conDatos,
    bool Function()? sinRed,
    DateTime Function()? reloj,
    this.escucharRed = true,
  })  : _calidad = calidad ?? (() => 'maxima'),
        _bajarFn = bajar,
        _carpetaFn = carpeta,
        _conDatos = conDatos ?? (() => Red.conDatos),
        _sinRed = sinRed ?? (() => Red.sinRed),
        _reloj = reloj ?? DateTime.now;

  final bool Function() _activa;
  final int Function() _topeMb;
  final MotorLocal? _motor;
  final String Function() _calidad;
  final Future<PistaPrevia> Function(String videoId)? _bajarFn;
  final Future<Directory> Function()? _carpetaFn;
  final bool Function() _conDatos;
  final bool Function() _sinRed;
  final DateTime Function() _reloj;

  /// Si sigue los cambios de red (en las pruebas no).
  final bool escucharRed;

  /// Si una canción falla, no se reintenta hasta pasado esto.
  static const esperaTrasFallo = Duration(minutes: 30);

  /// Si YouTube frena la conexión, no se adelanta nada durante esto.
  static const esperaTrasBloqueo = Duration(minutes: 15);

  /// Tope de una descarga (con buena wifi una canción tarda segundos).
  static const tiempoMaximo = Duration(minutes: 3);

  final Map<String, ArchivoPrevio> _indice = {};
  final Map<String, DateTime> _fallos = {};
  DateTime? _frenoHasta;
  Directory? _dir;
  Future<void>? _abriendo;
  bool _bajando = false;
  bool _cancelar = false;
  bool _oyendoRed = false;
  bool _cerrada = false;
  List<String> _deseadas = const [];
  String _sonando = '';

  bool get puedeAhora => puedeBajarPrevia(activa: _activa(), conDatos: _conDatos(), sinRed: _sinRed());

  int get _topeBytes => (_topeMb().clamp(50, 4000)) * 1024 * 1024;

  /// Lo que ocupa ahora (bytes) y cuántas canciones hay.
  int get bytesUsados => _indice.values.fold(0, (s, a) => s + a.bytes);
  int get cuantas => _indice.length;

  /// ¿Bajó ya esta canción?
  bool tiene(String videoId) => _indice.containsKey(videoId);

  /// ¿Esta ruta es de la caché previa?
  bool esSuya(String ruta) {
    final d = _dir;
    return d != null && ruta.isNotEmpty && p.isWithin(d.path, ruta);
  }

  /// La copia lista de [videoId] (o null). Con [usar] se apunta como recién usada (lo último que se
  /// borra): así lo hace el reproductor al abrirla.
  String? ruta(String videoId, {bool usar = false}) {
    if (videoId.isEmpty) return null;
    final a = _indice[videoId];
    if (a == null) return null;
    try {
      if (!File(a.ruta).existsSync()) {
        _indice.remove(videoId); // el sistema vació la caché
        return null;
      }
    } catch (_) {
      return null;
    }
    if (!usar) return a.ruta;
    a.usado = _reloj();
    // que el orden de uso sobreviva a cerrar la app (es lo que se mira al abrirla)
    unawaited(File(a.ruta).setLastModified(a.usado).catchError((_) {}));
    return a.ruta;
  }

  /// Las próximas de la cola (video_id, en orden) y la que suena: baja lo que falte, si se puede.
  void pedir(List<String> proximas, {String sonando = ''}) {
    if (_cerrada) return;
    _deseadas = List.unmodifiable(proximas.take(cuantasPrevias));
    _sonando = sonando;
    if (!_activa()) return;
    _escucharRed();
    if (!_bajando) _tanda = _bombear();
  }

  Future<void>? _tanda;

  /// Para las pruebas: espera a que termine lo que se está bajando.
  @visibleForTesting
  Future<void> esperar() async => await _tanda;

  /// Una copia que no se pudo reproducir: fuera (la próxima vez suena por internet).
  void descartar(String videoId) {
    final a = _indice.remove(videoId);
    if (a != null) unawaited(_borrar(a.ruta));
    _fallos[videoId] = _reloj();
  }

  /// Borra todo lo adelantado (al apagar el ajuste).
  Future<void> vaciar() async {
    if (_bajando) _cancelar = true;
    final todos = _indice.values.toList();
    _indice.clear();
    for (final a in todos) {
      await _borrar(a.ruta);
    }
  }

  void cerrar() {
    _cerrada = true;
    _cancelar = true;
    if (_oyendoRed) Red.cambios.removeListener(_alCambiarRed);
    _oyendoRed = false;
  }

  void _escucharRed() {
    if (_oyendoRed || !escucharRed) return;
    _oyendoRed = true;
    Red.cambios.addListener(_alCambiarRed);
  }

  void _alCambiarRed() {
    if (!puedeAhora) {
      // pasó a datos: lo que se estaba bajando se deja (se retoma con wifi)
      if (_bajando) _cancelar = true;
      return;
    }
    if (!_bajando) _tanda = _bombear();
  }

  /// La carpeta y lo que ya había de otras veces.
  Future<void> abrir() => _abriendo ??= _abrir();

  Future<void> _abrir() async {
    try {
      final base = _carpetaFn != null ? await _carpetaFn() : await getTemporaryDirectory();
      final d = Directory(_carpetaFn != null ? base.path : p.join(base.path, 'caudal_previa'));
      if (!await d.exists()) await d.create(recursive: true);
      _dir = d;
      await for (final e in d.list()) {
        if (e is! File) continue;
        final nombre = p.basename(e.path);
        if (nombre.endsWith('.part')) {
          await _borrar(e.path); // a medias de otra vez
          continue;
        }
        final punto = nombre.lastIndexOf('.');
        final vid = punto > 0 ? nombre.substring(0, punto) : nombre;
        try {
          final st = await e.stat();
          if (st.size <= 0) {
            await _borrar(e.path);
            continue;
          }
          _indice[vid] = ArchivoPrevio(vid, e.path, st.size, st.modified);
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('Caudal: sin carpeta para la descarga previa ($e)');
    }
  }

  Future<void> _bombear() async {
    if (_bajando || _cerrada) return;
    _bajando = true;
    try {
      await abrir();
      if (_dir == null) return;
      while (!_cerrada && !_cancelar && puedeAhora) {
        final ahora = _reloj();
        final freno = _frenoHasta;
        if (freno != null && ahora.isBefore(freno)) return;
        _fallos.removeWhere((_, t) => ahora.difference(t) > esperaTrasFallo);
        final falta = elegirPrevias(_deseadas, yaEstan: _indice.keys.toSet(), evitar: _fallos.keys.toSet());
        if (falta.isEmpty) return;
        await _bajarUna(falta.first);
      }
    } finally {
      _bajando = false;
      _cancelar = false;
    }
  }

  Future<PistaPrevia> _pistaDeYoutube(String vid) async {
    final motor = _motor;
    if (motor == null) throw StateError('sin motor');
    final m = await motor.manifiesto(vid).timeout(const Duration(seconds: 30));
    final audio = Streams.elegirAudio(m.audioOnly.toList(), calidad: _calidad(), soloAac: Streams.soloAac);
    if (audio == null) throw Exception('YouTube no dio ninguna pista de sonido.');
    return (
      datos: motor.cliente.videos.streamsClient.get(audio),
      extension: audio.container.name,
      bytes: audio.size.totalBytes,
    );
  }

  Future<void> _bajarUna(String vid) async {
    final dir = _dir!;
    final parte = File(p.join(dir.path, '$vid.part'));
    IOSink? salida;
    try {
      final pista = await (_bajarFn ?? _pistaDeYoutube)(vid).timeout(const Duration(seconds: 40));
      if (pista.bytes > maximoPorPistaBytes || pista.bytes > _topeBytes ~/ 3) {
        _fallos[vid] = _reloj(); // demasiado larga para adelantarla
        return;
      }
      await _recortar(hueco: pista.bytes > 0 ? pista.bytes : 8 << 20);
      salida = parte.openWrite();
      var hecho = 0;
      final fin = _reloj().add(tiempoMaximo);
      await for (final trozo in pista.datos) {
        if (_cancelar || _cerrada || !puedeAhora) throw const _Cancelada();
        if (_reloj().isAfter(fin)) throw TimeoutException('descarga previa lenta');
        salida.add(trozo);
        hecho += trozo.length;
        if (hecho > maximoPorPistaBytes) throw Exception('demasiado grande');
      }
      await salida.flush();
      await salida.close();
      salida = null;
      if (hecho <= 0 || (pista.bytes > 0 && hecho < pista.bytes)) throw Exception('llegó incompleta');
      final ext = pista.extension.isEmpty ? 'webm' : pista.extension;
      final destino = p.join(dir.path, '$vid.$ext');
      await parte.rename(destino);
      _indice[vid] = ArchivoPrevio(vid, destino, hecho, _reloj());
      debugPrint('Caudal: adelantada $vid (${hecho ~/ 1024} KB) · caché previa ${bytesUsados ~/ (1 << 20)} MB');
      await _recortar();
    } on _Cancelada {
      // pasó a datos o se apagó: se retoma con wifi, sin contarlo como fallo
    } catch (e) {
      if (bloqueoDeYoutube(e) == BloqueoYoutube.bot) {
        // YouTube frenó la conexión: se para un buen rato (lo que suena tiene prioridad)
        _frenoHasta = _reloj().add(esperaTrasBloqueo);
        debugPrint('Caudal: descarga previa en pausa ${esperaTrasBloqueo.inMinutes} min (YouTube frenó la conexión)');
      } else {
        _fallos[vid] = _reloj();
        debugPrint('Caudal: no se pudo adelantar $vid ($e)');
      }
    } finally {
      try {
        await salida?.close();
      } catch (_) {}
      if (await parte.exists()) await _borrar(parte.path);
    }
  }

  /// Deja la caché por debajo del tope (con sitio para [hueco] bytes más).
  Future<void> _recortar({int hueco = 0}) async {
    final fuera = sobrantesPrevia(_indice.values.toList(), _topeBytes,
        proteger: {_sonando, ..._deseadas}, hueco: hueco);
    for (final a in fuera) {
      _indice.remove(a.videoId);
      await _borrar(a.ruta);
    }
  }

  static Future<void> _borrar(String ruta) async {
    try {
      await File(ruta).delete();
    } catch (_) {}
  }

  @visibleForTesting
  bool get frenada {
    final f = _frenoHasta;
    return f != null && _reloj().isBefore(f);
  }

  @visibleForTesting
  Set<String> get fallidas => _fallos.keys.toSet();
}

class _Cancelada implements Exception {
  const _Cancelada();
}
