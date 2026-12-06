/// El modo «Descubrir»: fragmentos de 15 s de canciones que aún no has oído, una tras otra. A la derecha va a
/// Tus me gusta, a la izquierda se salta y arriba se guarda (en la cola o en una lista).
///
/// El mazo sale del recomendador: primero «Descubre para ti» de hoy y, cuando se acaba, canciones parecidas a
/// las que te gustaron aquí (o a tus me gusta). Lo que ya pasó por Descubrir no vuelve (se recuerda en la
/// colección, clave [Descubrir.claveVistas]). Misma lógica que en el escritorio (escritorio/descargador/descubrir.py).
library;

import 'dart:math';

import 'coleccion.dart';
import 'historias.dart' show inicioSugerido;
import 'recomendador.dart';

class Descubrir {
  Descubrir._();

  static const claveVistas = 'descubrir_vistas';
  static const topeVistas = 800;

  /// Lo que dura cada fragmento.
  static const segundos = 15;

  /// Con menos de esto en el mazo se busca más.
  static const minimoMazo = 4;

  static String id(Json p) => '${p['video_id'] ?? ''}';

  /// La canción lista para la colección (con su clave aunque venga sin ella).
  static Json pistaLista(Json p) {
    final vid = id(p);
    if ('${p['clave'] ?? ''}'.isNotEmpty || vid.isEmpty) return p;
    return {...p, 'clave': 'yt:$vid'};
  }

  /// De [candidatas], las que sirven para Descubrir: con video, sin repetir, no oídas, no vistas aquí y que no
  /// están ya en el mazo ([fuera]).
  static List<Json> nuevas(List<Json> candidatas,
      {Set<String> vistas = const {}, Set<String> oidas = const {}, Set<String> fuera = const {}}) {
    final salida = <Json>[];
    final puestos = <String>{};
    for (final p in candidatas) {
      final v = id(p);
      if (v.isEmpty || vistas.contains(v) || oidas.contains(v) || fuera.contains(v) || !puestos.add(v)) continue;
      salida.add(pistaLista(p));
    }
    return salida;
  }

  /// El segundo donde empieza el fragmento: hacia un tercio de la canción (donde suele estar el estribillo).
  static int inicio(Json p) {
    final d = p['duracion'];
    final dur = d is num ? d.toInt() : int.tryParse('${d ?? ''}') ?? 0;
    if (dur <= 0) return 45;
    return inicioSugerido(dur, const []);
  }
}

/// De dónde salen las canciones del mazo (se cambian en las pruebas).
class FuentesDescubrir {
  const FuentesDescubrir({
    required this.deHoy,
    required this.parecidas,
    required this.oidas,
    required this.meGusta,
    required this.leerVistas,
    required this.guardarVistas,
    this.anotarSalto,
  });

  /// Las de «Descubre para ti» de hoy.
  final Future<List<Json>> Function() deHoy;

  /// Canciones parecidas a una.
  final Future<List<Json>> Function(Json semilla) parecidas;

  /// Los video id que ya escuchaste alguna vez.
  final Future<Set<String>> Function() oidas;

  /// Tus me gusta recientes (semillas cuando no hay otra).
  final Future<List<Json>> Function() meGusta;
  final Future<List<String>> Function() leerVistas;
  final Future<void> Function(List<String> vistas) guardarVistas;

  /// Saltar enseña al recomendador (como saltar en el reproductor).
  final Future<void> Function(Json pista)? anotarSalto;

  factory FuentesDescubrir.de(Coleccion c) => FuentesDescubrir(
        deHoy: () async {
          final mix = await Recomendador.descubrir(c);
          final l = mix?['pistas'];
          return [for (final p in (l is List ? l : const [])) if (p is Map) Map<String, dynamic>.from(p)];
        },
        parecidas: (semilla) async {
          final mix = await Recomendador.similares(c, semilla);
          final l = mix['pistas'];
          return [for (final p in (l is List ? l : const [])) if (p is Map) Map<String, dynamic>.from(p)];
        },
        oidas: () async => (await Recomendador.gusto(c)).oidas,
        meGusta: () => c.meGustaRecientes(40),
        leerVistas: () async {
          final v = await c.estado(Descubrir.claveVistas);
          final l = v is Map ? v['ids'] : v;
          return [for (final x in (l is List ? l : const [])) '$x'];
        },
        guardarVistas: (l) => c.guardarEstado(Descubrir.claveVistas, {'ids': l}),
        anotarSalto: (p) => Recomendador.anotarSalto(c, p),
      );
}

/// El mazo de Descubrir: la canción de arriba ([actual]) y las que vienen.
class MazoDescubrir {
  MazoDescubrir(this.fuentes, {Random? azar}) : _azar = azar ?? Random();

  final FuentesDescubrir fuentes;
  final Random _azar;

  final List<Json> mazo = [];
  final List<String> _vistas = [];
  Set<String> _oidas = {};
  final List<Json> _semillas = [];
  final Set<String> _semillasUsadas = {};
  bool _buscando = false;
  bool preparado = false;

  /// Cuántas canciones pasaron en esta sesión, y cuántas fueron a me gusta.
  int pasadas = 0, gustadas = 0;

  Json? get actual => mazo.isEmpty ? null : mazo.first;
  Json? get siguiente => mazo.length < 2 ? null : mazo[1];
  bool get vacio => mazo.isEmpty;
  bool get buscando => _buscando;

  Set<String> get _fuera => {for (final p in mazo) Descubrir.id(p)};

  /// Lee lo ya visto y lo que oíste y arma el mazo. Devuelve si hay algo que sonar.
  Future<bool> preparar() async {
    try {
      _vistas
        ..clear()
        ..addAll(await fuentes.leerVistas());
    } catch (_) {}
    try {
      _oidas = await fuentes.oidas();
    } catch (_) {}
    try {
      mazo.addAll(Descubrir.nuevas(await fuentes.deHoy(), vistas: _vistas.toSet(), oidas: _oidas, fuera: _fuera));
    } catch (_) {}
    preparado = true;
    if (mazo.length < Descubrir.minimoMazo) await rellenar();
    return mazo.isNotEmpty;
  }

  /// Busca más canciones parecidas a una semilla (lo que te gustó aquí, si no tus me gusta).
  Future<void> rellenar() async {
    if (_buscando) return;
    _buscando = true;
    try {
      for (var intento = 0; intento < 3 && mazo.length < Descubrir.minimoMazo; intento++) {
        final semilla = await _semilla();
        if (semilla == null) break;
        try {
          final mas = Descubrir.nuevas(await fuentes.parecidas(semilla),
              vistas: _vistas.toSet(), oidas: _oidas, fuera: _fuera);
          mazo.addAll(mas.take(25));
        } catch (_) {}
      }
    } finally {
      _buscando = false;
    }
  }

  Future<Json?> _semilla() async {
    for (final s in _semillas.reversed) {
      if (_semillasUsadas.add(Descubrir.id(s))) return s;
    }
    try {
      final gustan = [for (final p in await fuentes.meGusta()) if (!_semillasUsadas.contains(Descubrir.id(p)) && Descubrir.id(p).isNotEmpty) p];
      if (gustan.isEmpty) return null;
      final s = gustan[_azar.nextInt(min(gustan.length, 12))];
      _semillasUsadas.add(Descubrir.id(s));
      return s;
    } catch (_) {
      return null;
    }
  }

  /// La de arriba se va: [como] es «me_gusta», «saltar» o «guardar». Se recuerda para no volver a mostrarla
  /// y, si quedan pocas, se buscan más.
  Future<void> pasar(String como) async {
    final p = actual;
    if (p == null) return;
    mazo.removeAt(0);
    pasadas++;
    final v = Descubrir.id(p);
    _vistas
      ..remove(v)
      ..add(v);
    while (_vistas.length > Descubrir.topeVistas) {
      _vistas.removeAt(0);
    }
    if (como == 'me_gusta' || como == 'guardar') _semillas.add(p);
    if (como == 'me_gusta') gustadas++;
    try {
      await fuentes.guardarVistas(List.of(_vistas));
    } catch (_) {}
    if (como == 'saltar') {
      try {
        await fuentes.anotarSalto?.call(p);
      } catch (_) {}
    }
    if (mazo.length < Descubrir.minimoMazo) await rellenar();
  }
}
