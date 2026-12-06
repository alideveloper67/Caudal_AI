import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'fiesta.dart';
import 'juntos.dart' show CanalRealtime;
import 'ritmo.dart';
import 'duracion_segura.dart';

/// Unirse desde la app a la fiesta de un amigo: pedir canciones (de la búsqueda o de tu música, con
/// el ritmo que ya midió tu teléfono para que su DJ las ordene mejor), votar y ver qué suena.
///
/// Es lo mismo que hace la página web /fiesta (web/fiesta.js) con las mismas funciones de
/// supabase/fiesta.sql y fiesta_dj.sql: el invitado se identifica con un token al azar que guarda
/// este aparato (en la base solo queda su md5). No hace falta cuenta.

/// Un token nuevo de invitado (32 caracteres base64url, como el de la web).
String nuevoTokenFiesta([Random? azar]) {
  final r = azar ?? Random.secure();
  const abc = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
  return String.fromCharCodes([for (var i = 0; i < 32; i++) abc.codeUnitAt(r.nextInt(64))]);
}

bool tokenFiestaValido(String? t) => t != null && RegExp(r'^[A-Za-z0-9_-]{16,64}$').hasMatch(t);

/// El código escrito por la persona («abc 234», «ABC-234», o el enlace entero) → «ABC234», o ''.
String normalizarCodigoFiesta(String texto) {
  var t = texto.trim();
  final m = RegExp(r'/fiesta/([^/?#\s]+)', caseSensitive: false).firstMatch(t);
  if (m != null) t = m.group(1)!;
  t = t.toUpperCase().replaceAll(RegExp(r'[\s-]+'), '');
  if (t.length != 6 || t.split('').any((c) => !alfabetoFiesta.contains(c))) return '';
  return t;
}

/// Lo que se manda al pedir una canción: lo de siempre y, si se sabe, su ritmo.
Json pistaParaPedir(Json pista, AnalisisRitmo? ritmo) => {
      'video_id': '${pista['video_id'] ?? ''}',
      'titulo': '${pista['titulo'] ?? ''}',
      'artista': '${pista['artista'] ?? ''}',
      'miniatura': '${pista['miniatura'] ?? ''}',
      'duracion': segundosDe(pista['duracion']),
      if (ritmo != null && ritmo.valido) ...{
        'bpm': double.parse(ritmo.bpm.toStringAsFixed(2)),
        'energia': double.parse(ritmo.energia.clamp(0.0, 1.0).toStringAsFixed(3)),
        if (ritmo.camelotFiable.isNotEmpty) 'camelot': ritmo.camelotFiable,
        if (ritmo.camelotFiable.isNotEmpty) 'tono_conf': double.parse(ritmo.tonoConf.clamp(0.0, 1.0).toStringAsFixed(3)),
      },
    };

/// ¿Cuántas puede pedir todavía? null = sin límite.
int? quedanPorPedir(EstadoFiesta? e) {
  if (e == null || !e.abierta) return 0;
  if (e.limite <= 0) return null;
  return max(0, e.limite - e.mias);
}

String textoQuedan(EstadoFiesta? e) {
  if (e == null || !e.abierta) return '';
  if (e.rechazos >= 3) return 'El anfitrión no aprobó 3 de tus pedidos: ahora solo puedes votar.';
  final q = quedanPorPedir(e);
  if (q == null) return 'Puedes pedir todas las que quieras.';
  if (q == 0) return e.limite == 1 ? 'Ya pediste tu canción. Ahora toca votar.' : 'Ya pediste tus ${e.limite} canciones. Ahora toca votar.';
  return q == 1 ? 'Te queda 1 canción por pedir.' : 'Te quedan $q canciones por pedir.';
}

/// ¿Ya está pedida (esperando, en la cola o sonando)?
bool yaPedida(EstadoFiesta? e, String videoId) {
  if (e == null) return false;
  return e.cola.any((c) => c.videoId == videoId) ||
      e.misPedidos.any((c) => c.videoId == videoId && c.esperando) ||
      e.sonando?.videoId == videoId ||
      e.sonadas.any((c) => c.videoId == videoId);
}

class FiestaInvitado extends ChangeNotifier {
  FiestaInvitado({required this.codigo, required this.token, this.nombre = '', LlamadaFiesta? llamar,
      this.conTiempoReal = true, this.ritmoDe})
      : _llamar = llamar ?? llamarFiesta;

  final String codigo;
  final String token;
  String nombre;
  final LlamadaFiesta _llamar;
  final bool conTiempoReal;

  /// El ritmo que midió este aparato de una pista (para que el DJ del anfitrión la ordene).
  final AnalisisRitmo? Function(Json pista)? ritmoDe;

  EstadoFiesta? estado;
  String? error;
  bool conectado = false;
  bool terminada = false;
  final Set<String> pidiendo = {};
  final Set<int> votando = {};

  CanalRealtime? _canal;
  Timer? _sondeo;
  bool _pidiendoVer = false;
  bool _otraVez = false;

  String get enlace => enlaceFiesta(codigo);

  /// Entra a la fiesta. Lanza [ErrorFiesta] si no existe o ya terminó.
  Future<void> entrar() async {
    _aplicar(await _llamar('fiesta_entrar', {'p_codigo': codigo, 'p_invitado': token, 'p_nombre': nombre.trim()}));
    _sondeo = Timer.periodic(const Duration(seconds: 20), (_) => refrescar());
    if (conTiempoReal) {
      final canal = CanalRealtime('realtime:fiesta-$codigo',
          clavePresencia: 'invitado-${token.substring(0, 8)}',
          alMensaje: (evento, datos) {
            final v = datos['version'];
            if (evento == 'cambio' && (v is num ? v.toInt() : 0) > (estado?.version ?? 0)) refrescar();
          },
          alEstadoConexion: (si) {
            conectado = si;
            if (si) refrescar();
            notifyListeners();
          });
      _canal = canal;
      unawaited(canal.abrir().then((_) {
        conectado = true;
        notifyListeners();
      }, onError: (_) {}));
    }
  }

  void _aplicar(Object? d) {
    final e = EstadoFiesta.desde(d);
    if (e == null) {
      terminada = true;
      notifyListeners();
      return;
    }
    if (estado != null && e.version < estado!.version) return;
    estado = e;
    if (!e.abierta) {
      terminada = true;
      _soltar();
    }
    notifyListeners();
  }

  Future<void> refrescar() async {
    if (_pidiendoVer) {
      _otraVez = true;
      return;
    }
    _pidiendoVer = true;
    try {
      _aplicar(await _llamar('fiesta_ver', {'p_codigo': codigo, 'p_invitado': token}));
    } catch (_) {
      // se reintenta con el siguiente aviso
    } finally {
      _pidiendoVer = false;
    }
    if (_otraVez) {
      _otraVez = false;
      await refrescar();
    }
  }

  /// Pide una canción (una pista de Caudal). Devuelve true si entró (a la cola o esperando).
  Future<bool> pedir(Json pista) async {
    final vid = '${pista['video_id'] ?? ''}';
    if (!RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(vid)) {
      error = 'Solo se pueden pedir canciones de YouTube Music.';
      notifyListeners();
      return false;
    }
    if (pidiendo.contains(vid)) return false;
    pidiendo.add(vid);
    notifyListeners();
    try {
      final ritmo = ritmoDe?.call(pista);
      _aplicar(await _llamar('fiesta_anadir', {
        'p_codigo': codigo, 'p_invitado': token, 'p_pista': pistaParaPedir(pista, ritmo), 'p_nombre': nombre.trim(),
      }));
      error = null;
      return true;
    } on ErrorFiesta catch (e) {
      error = e.mensaje;
      unawaited(refrescar());
      return false;
    } finally {
      pidiendo.remove(vid);
      notifyListeners();
    }
  }

  /// Vota (o quita el voto) a una canción de la cola.
  Future<void> votar(CancionFiesta c, bool voto) async {
    if (votando.contains(c.id)) return;
    votando.add(c.id);
    notifyListeners();
    try {
      _aplicar(await _llamar('fiesta_votar', {'p_codigo': codigo, 'p_invitado': token, 'p_cancion': c.id, 'p_voto': voto}));
      error = null;
    } on ErrorFiesta catch (e) {
      error = e.mensaje;
      unawaited(refrescar());
    } finally {
      votando.remove(c.id);
      notifyListeners();
    }
  }

  Future<void> _soltar() async {
    _sondeo?.cancel();
    _sondeo = null;
    final c = _canal;
    _canal = null;
    if (c != null) await c.cerrar();
  }

  /// Sale de la fiesta (en este aparato; la fiesta sigue para los demás).
  Future<void> salir() => _soltar();

  @override
  void dispose() {
    unawaited(_soltar());
    super.dispose();
  }
}
