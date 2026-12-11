import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../reproduccion/jugador.dart';
import 'archivos_web.dart';
import 'nube.dart';
import 'social.dart';
import 'streams.dart' show Fuente;

// Tono de notificación propio (beneficio de donador, supabase/tono_donador.sql).
//
// El donador elige un tono y, cuando le escribe a alguien (chat o grupo), el teléfono Android de quien recibe
// suena con ese tono en vez del sonido normal. Quien recibe lo puede apagar con «Tonos de donadores» en
// Ajustes › Notificaciones (clave `tonos_donador`, encendido por defecto).
//
// Aquí: la lista cerrada (las mismas claves que la base y NotificacionesCaudal.kt), lo elegido por la cuenta
// (leer y guardar) y la escucha previa. Los sonidos son síntesis propias (herramientas/generar_tonos_aviso.py):
// assets/tonos/<clave>.ogg para escuchar aquí y res/raw/tono_<clave>.ogg para Android.

/// Un tono de la lista.
@immutable
class TonoAvisoDef {
  const TonoAvisoDef(this.clave, this.nombre, this.detalle);
  final String clave, nombre, detalle;

  bool get normal => clave == TonosAviso.normal;
  String get asset => 'assets/tonos/$clave.ogg';
}

class TonosAviso {
  TonosAviso._();

  /// Sin tono propio: suena el sonido normal de los mensajes.
  static const normal = 'ninguno';

  /// La clave del interruptor de quien recibe (Ajustes › Notificaciones).
  static const interruptor = 'tonos_donador';

  /// En el mismo orden que `tonos_aviso_validos()`.
  static const tonos = [
    TonoAvisoDef('ninguno', 'Sonido normal', 'El de siempre de los mensajes'),
    TonoAvisoDef('gota', 'Gota', 'Dos gotitas de agua'),
    TonoAvisoDef('campanita', 'Campanita', 'Dos campanadas claras'),
    TonoAvisoDef('burbujas', 'Burbujas', 'Burbujas que suben'),
    TonoAvisoDef('arpa', 'Arpa', 'Un arpegio de arpa'),
    TonoAvisoDef('marimba', 'Marimba', 'Tres notas de madera'),
    TonoAvisoDef('estrella', 'Estrella fugaz', 'Destellos que suben'),
    TonoAvisoDef('pixel', 'Píxel', 'Como un videojuego clásico'),
    TonoAvisoDef('cristal', 'Cristal', 'Un toque de copa'),
    TonoAvisoDef('silbido', 'Silbido', 'Un silbido amable'),
    TonoAvisoDef('acorde', 'Acorde feliz', 'Un rasgueo alegre'),
    TonoAvisoDef('kalimba', 'Kalimba', 'Notas de kalimba'),
  ];

  static List<String> get claves => [for (final t in tonos) t.clave];

  /// La clave limpia ([normal] si no está en la lista).
  static String clave(Object? v) {
    final t = '${v ?? ''}'.trim().toLowerCase();
    return tonos.any((x) => x.clave == t) ? t : normal;
  }

  static TonoAvisoDef def(String? clave) => tonos.firstWhere((t) => t.clave == clave, orElse: () => tonos.first);
}

// =============================================================== lo mío

/// El tono que eligió la cuenta (tal cual está guardado, aunque ahora no tenga beneficios).
class MiTonoAviso extends ChangeNotifier {
  MiTonoAviso._();
  static final MiTonoAviso i = MiTonoAviso._();

  String tono = TonosAviso.normal;
  String _cuenta = '';

  void leer(Object? v) {
    final m = v is List && v.isNotEmpty ? v.first : v;
    if (m is! Map) return;
    tono = TonosAviso.clave(m['tono']);
  }

  /// Primero lo guardado en el teléfono (instantáneo) y después lo de la nube.
  Future<void> cargar(String cuentaId, Social? social) async {
    if (cuentaId != _cuenta) {
      _cuenta = cuentaId;
      await _leerLocal();
    }
    if (social == null) return;
    try {
      final r = await social.sesion.rpc('mi_tono_aviso');
      if (r == null) return;
      leer(r);
      await _guardarLocal();
      notifyListeners();
    } catch (_) {
      // sin internet o sin la función en la base: se queda lo del teléfono
    }
  }

  /// Guarda [clave]. El servidor solo lo acepta de quien tiene beneficios vigentes.
  Future<void> guardar(Social social, String clave) async {
    final antes = tono;
    tono = TonosAviso.clave(clave);
    notifyListeners();
    try {
      await social.sesion.pedir('PATCH', 'perfiles?id=eq.${social.yo}', cuerpo: {'tono_aviso': tono});
      await _guardarLocal();
    } catch (e) {
      tono = antes;
      notifyListeners();
      if (e is SinConexion) throw const ErrorNube('Sin internet: no se pudo guardar. Inténtalo otra vez.');
      if (e is ErrorNube && e.mensaje.contains('respondió un error (4')) {
        throw const ErrorNube('Esto todavía no está disponible en tu cuenta. Prueba más tarde.');
      }
      if (e is ErrorNube) rethrow;
      throw const ErrorNube('No se pudo guardar. Revisa tu internet e inténtalo otra vez.');
    }
  }

  String get _clave => 'tono_aviso_$_cuenta';

  Future<void> _leerLocal() async {
    try {
      final p = await SharedPreferences.getInstance();
      final t = p.getString(_clave);
      if (t == null) return;
      leer(jsonDecode(t));
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _guardarLocal() async {
    if (_cuenta.isEmpty) return;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_clave, jsonEncode({'tono': tono}));
    } catch (_) {}
  }

  void reiniciar() {
    _cuenta = '';
    tono = TonosAviso.normal;
    notifyListeners();
  }
}

// =============================================================== escucha previa

/// Toca un tono para escucharlo antes de elegirlo. Motor propio (aparte de la música), creado al primer
/// toque y soltado tras un rato sin uso. Todo falla en silencio.
class EscuchaTono extends ChangeNotifier {
  EscuchaTono({
    Jugador Function()? fabrica,
    Future<Directory> Function()? carpeta,
    Future<Uint8List> Function(String asset)? cargarAsset,
    this.reposo = const Duration(seconds: 20),
    this.duracion = const Duration(milliseconds: 1600),
  })  : _fabrica = fabrica ?? Jugador.crearAparte,
        _carpeta = carpeta ?? getTemporaryDirectory,
        _cargarAsset = cargarAsset ?? _delBundle;

  static final EscuchaTono i = EscuchaTono();

  final Jugador Function() _fabrica;
  final Future<Directory> Function() _carpeta;
  final Future<Uint8List> Function(String asset) _cargarAsset;

  /// Sin sonar durante este tiempo, el motor se suelta.
  final Duration reposo;

  /// Cuánto se marca como «sonando» (los tonos duran como mucho 1,5 s).
  final Duration duracion;

  static const _version = 1;
  static Future<Uint8List> _delBundle(String a) async => (await rootBundle.load(a)).buffer.asUint8List();

  Jugador? _motor;
  Timer? _suelta, _fin;
  final Map<String, Future<String>> _rutas = {};

  /// El tono que está sonando ahora (para marcarlo en pantalla), o null.
  String? sonando;

  /// Cuántas veces sonó de verdad (para las pruebas).
  @visibleForTesting
  int sonados = 0;

  /// Suena [clave] (el «Sonido normal» no tiene archivo: no suena nada).
  Future<void> escuchar(String clave) async {
    final t = TonosAviso.def(TonosAviso.clave(clave));
    if (t.normal) return;
    sonando = t.clave;
    notifyListeners();
    _fin?.cancel();
    _fin = Timer(duracion, () {
      sonando = null;
      notifyListeners();
    });
    try {
      final ruta = await (_rutas[t.clave] ??= _preparar(t));
      final j = _motor ??= _fabrica();
      await j.setVolume(70);
      await j.open(Fuente.archivo(ruta));
      sonados++;
      _suelta?.cancel();
      _suelta = Timer(reposo, soltar);
    } catch (e) {
      _rutas.remove(t.clave); // que la próxima vez lo intente de nuevo
      debugPrint('escucha de tono: $e');
      await soltar();
    }
  }

  Future<String> _preparar(TonoAvisoDef t) async {
    final bytes = await _cargarAsset(t.asset);
    if (kIsWeb) return ArchivosWeb.urlTemporal(bytes, 'audio/ogg');
    final dir = Directory('${(await _carpeta()).path}${Platform.pathSeparator}caudal_tonos');
    if (!await dir.exists()) await dir.create(recursive: true);
    final f = File('${dir.path}${Platform.pathSeparator}${t.clave}_v$_version.ogg');
    if (await f.exists() && await f.length() == bytes.length) return f.path;
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    return (await tmp.rename(f.path)).path;
  }

  /// Suelta el motor (al estar en reposo, al fallar o al salir de la pantalla).
  Future<void> soltar() async {
    _suelta?.cancel();
    _suelta = null;
    final j = _motor;
    _motor = null;
    if (j == null) return;
    try {
      await j.dispose();
    } catch (_) {}
  }

  @override
  void dispose() {
    _fin?.cancel();
    unawaited(soltar());
    super.dispose();
  }
}
