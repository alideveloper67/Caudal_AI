import 'package:flutter/foundation.dart';

import 'nube.dart';

/// Seguir a alguien sin ser su amigo (pensado para DJs y artistas). Todo pasa por las funciones de
/// supabase/seguidores.sql; aquí solo se llaman y se convierten sus respuestas en objetos.
/// Seguir NO abre el chat: escribirse sigue siendo solo entre amigos.
///
/// Los modelos son tolerantes: un campo que falte o llegue raro no rompe nada.

String _s(Object? v, [String defecto = '']) => v == null ? defecto : '$v';
int _i(Object? v, [int defecto = 0]) => v is num ? v.toInt() : int.tryParse('$v') ?? defecto;
bool _b(Object? v, [bool defecto = false]) => v is bool ? v : (v == null ? defecto : '$v' == 'true');
DateTime? _f(Object? v) => v == null ? null : DateTime.tryParse('$v')?.toLocal();

/// Los contadores de un perfil (`perfil_seguimiento`).
@immutable
class Seguimiento {
  const Seguimiento({this.seguidores = 0, this.seguidos = 0, this.loSigo = false, this.meSigue = false,
      this.puedoSeguir = false});

  final int seguidores;
  final int seguidos;

  /// Quien mira ya sigue a esta persona.
  final bool loSigo;

  /// Esta persona sigue a quien mira.
  final bool meSigue;

  /// Quien mira podría empezar a seguirla (perfil público de mayor de edad o amigo, sin bloqueos).
  final bool puedoSeguir;

  /// El botón «Seguir / Siguiendo» solo sale si se puede seguir o ya se sigue.
  bool get mostrarBoton => loSigo || puedoSeguir;

  /// Null si el servidor dice que no se puede ver (o la respuesta no es un objeto).
  static Seguimiento? desde(Object? v) {
    if (v is! Map) return null;
    return Seguimiento(
      seguidores: _i(v['seguidores']).clamp(0, 1 << 31),
      seguidos: _i(v['seguidos']).clamp(0, 1 << 31),
      loSigo: _b(v['lo_sigo']),
      meSigue: _b(v['me_sigue']),
      puedoSeguir: _b(v['puedo_seguir']),
    );
  }

  Seguimiento copiar({int? seguidores, int? seguidos, bool? loSigo}) => Seguimiento(
        seguidores: seguidores ?? this.seguidores,
        seguidos: seguidos ?? this.seguidos,
        loSigo: loSigo ?? this.loSigo,
        meSigue: meSigue,
        puedoSeguir: puedoSeguir,
      );

  @override
  bool operator ==(Object other) =>
      other is Seguimiento && other.seguidores == seguidores && other.seguidos == seguidos &&
      other.loSigo == loSigo && other.meSigue == meSigue && other.puedoSeguir == puedoSeguir;

  @override
  int get hashCode => Object.hash(seguidores, seguidos, loSigo, meSigue, puedoSeguir);
}

/// Lo que responde `seguir` / `dejar_de_seguir`.
@immutable
class ResultadoSeguir {
  const ResultadoSeguir(this.estado, this.seguidores);

  static const siguiendo = 'siguiendo';
  static const noSigues = 'no_sigues';
  static const noDisponible = 'no_disponible';
  static const limite = 'limite';

  final String estado;
  final int seguidores;

  bool get sigue => estado == siguiendo;

  static ResultadoSeguir desde(Object? v, {required bool alSeguir}) {
    final m = v is Map ? v : const {};
    final e = _s(m['estado']);
    const validos = {siguiendo, noSigues, noDisponible, limite};
    return ResultadoSeguir(
        validos.contains(e) ? e : (alSeguir ? noDisponible : noSigues), _i(m['seguidores']).clamp(0, 1 << 31));
  }

  /// Aviso en lenguaje normal cuando no se pudo seguir (null si salió bien).
  String? get aviso => switch (estado) {
        noDisponible => 'No puedes seguir a esta persona. Puede que su perfil sea privado.',
        limite => 'Hoy ya empezaste a seguir a muchas personas. Podrás seguir a más mañana.',
        _ => null,
      };
}

/// Una persona dentro de las listas de seguidores o seguidos.
@immutable
class Seguidor {
  const Seguidor({required this.id, required this.usuario, this.nombre = '', this.fotoUrl = '', this.desde,
      this.loSigo = false, this.meSigue = false, this.esYo = false});

  final String id;
  final String usuario;
  final String nombre;
  final String fotoUrl;
  final DateTime? desde;

  /// Quien mira la lista sigue a esta persona.
  final bool loSigo;

  /// Esta persona sigue a quien mira la lista.
  final bool meSigue;

  /// Es quien mira la lista.
  final bool esYo;

  String get visible => nombre.trim().isNotEmpty ? nombre.trim() : usuario;

  /// Texto del botón de la fila: «Seguir de vuelta» si ya te sigue.
  String get textoBoton => loSigo ? 'Siguiendo' : (meSigue ? 'Seguir de vuelta' : 'Seguir');

  /// Null si la fila no sirve (sin usuario).
  static Seguidor? desdeMapa(Object? v) {
    if (v is! Map) return null;
    final u = _s(v['usuario']).trim();
    if (u.isEmpty) return null;
    return Seguidor(
      id: _s(v['id']),
      usuario: u,
      nombre: _s(v['nombre']),
      fotoUrl: _s(v['foto_url']),
      desde: _f(v['desde']),
      loSigo: _b(v['lo_sigo']),
      meSigue: _b(v['me_sigue']),
      esYo: _b(v['es_yo']),
    );
  }

  static List<Seguidor> lista(Object? v) =>
      v is List ? [for (final x in v) desdeMapa(x)].whereType<Seguidor>().toList() : const [];

  Seguidor conLoSigo(bool sigo) => Seguidor(
      id: id, usuario: usuario, nombre: nombre, fotoUrl: fotoUrl, desde: desde, loSigo: sigo, meSigue: meSigue,
      esYo: esYo);
}

/// Números cortos para los contadores: 950 · 12,3 mil · 1,2 M.
String numeroCorto(int n) {
  String uno(double v) {
    final t = v >= 100 ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
    return (t.endsWith('.0') ? t.substring(0, t.length - 2) : t).replaceAll('.', ',');
  }

  if (n < 10000) return '$n';
  if (n < 1000000) return '${uno(n / 1000)} mil';
  return '${uno(n / 1000000)} M';
}

/// La capa de datos de los seguidores.
class SeguidoresApi {
  SeguidoresApi(this.sesion);
  final Sesion sesion;

  /// Cuántas filas pide cada página de las listas.
  static const porPagina = 30;

  static String limpio(String usuario) => usuario.trim().replaceFirst(RegExp(r'^@+'), '').trim().toLowerCase();

  Future<Seguimiento?> de(String usuario) async =>
      Seguimiento.desde(await sesion.rpc('perfil_seguimiento', {'p_usuario': limpio(usuario)}));

  Future<ResultadoSeguir> seguir(String usuario) async =>
      ResultadoSeguir.desde(await sesion.rpc('seguir', {'p_usuario': limpio(usuario)}), alSeguir: true);

  Future<ResultadoSeguir> dejarDeSeguir(String usuario) async =>
      ResultadoSeguir.desde(await sesion.rpc('dejar_de_seguir', {'p_usuario': limpio(usuario)}), alSeguir: false);

  Future<List<Seguidor>> seguidores(String usuario, {String busqueda = '', int desde = 0}) async =>
      Seguidor.lista(await sesion.rpc('seguidores_de', {
        'p_usuario': limpio(usuario), 'p_limite': porPagina, 'p_desde': desde, 'p_busqueda': busqueda.trim(),
      }));

  Future<List<Seguidor>> seguidos(String usuario, {String busqueda = '', int desde = 0}) async =>
      Seguidor.lista(await sesion.rpc('seguidos_de', {
        'p_usuario': limpio(usuario), 'p_limite': porPagina, 'p_desde': desde, 'p_busqueda': busqueda.trim(),
      }));
}

/// El estado de seguimiento de UN perfil abierto: lo comparten el botón «Seguir» y los contadores.
/// Seguir se marca al instante; si el servidor dice que no, vuelve a como estaba.
class SeguimientoControl extends ChangeNotifier {
  SeguimientoControl(this.api, this.usuario);

  final SeguidoresApi? api;
  final String usuario;

  Seguimiento? _dato;
  bool _ocupado = false;
  bool _cerrado = false;

  Seguimiento? get dato => _dato;
  bool get ocupado => _ocupado;

  /// Usa unos contadores que ya llegaron por otro lado (la lista de «Perfiles de Caudal»), sin pedir nada.
  void poner(Seguimiento d) {
    if (_cerrado) return;
    _dato = d;
    notifyListeners();
  }

  /// Pide los contadores (sin red, se queda como estaba).
  Future<void> cargar() async {
    final a = api;
    if (a == null) return;
    try {
      final d = await a.de(usuario);
      if (_cerrado) return;
      _dato = d;
      notifyListeners();
    } catch (_) {}
  }

  /// Sigue o deja de seguir. Devuelve un aviso para enseñar (null si todo fue bien).
  Future<String?> alternar() async {
    final a = api;
    final d = _dato;
    if (a == null || d == null || _ocupado) return null;
    final seguir = !d.loSigo;
    _ocupado = true;
    _dato = d.copiar(loSigo: seguir, seguidores: (d.seguidores + (seguir ? 1 : -1)).clamp(0, 1 << 31));
    notifyListeners();
    try {
      final r = seguir ? await a.seguir(usuario) : await a.dejarDeSeguir(usuario);
      if (_cerrado) return null;
      // si no se pudo seguir, vuelve a como estaba; si no, manda el número del servidor
      _dato = seguir && !r.sigue ? d : d.copiar(loSigo: r.sigue, seguidores: r.seguidores);
      return seguir ? r.aviso : null;
    } catch (e) {
      if (!_cerrado) _dato = d;
      return e is ErrorNube ? e.mensaje : 'No se pudo conectar. Revisa tu internet y vuelve a probar.';
    } finally {
      _ocupado = false;
      if (!_cerrado) notifyListeners();
    }
  }

  @override
  void dispose() {
    _cerrado = true;
    super.dispose();
  }
}
