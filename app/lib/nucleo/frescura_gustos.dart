/// Cuándo rehacer lo que se arma «para ti» (mixes diarios, «Descubre para ti», «Canciones para ti»).
///
/// Antes cada lista automática se armaba UNA vez al día y quedaba guardada con la fecha como única llave:
/// lo que escucharas, marcaras con me gusta o saltaras después no la cambiaba hasta el día siguiente. Ahora
/// cada lista guarda junto a ella la [HuellaGustos] con la que se armó (cuántas escuchas, me gusta y saltos
/// había) y se rehace cuando esa huella cambia lo bastante ([FrescuraGustos.hayQueRehacer]).
///
/// Mientras una lista está sonando no se toca ([FrescuraGustos.enUso]): se rehace al volver.
library;

import 'coleccion.dart';

/// Lo que dice cuánto cambió tu gusto: se lee con tres consultas mínimas.
class HuellaGustos {
  const HuellaGustos({this.escuchas = 0, this.ultimaEscucha = 0, this.meGusta = 0, this.ultimoMeGusta = 0,
      this.saltos = 0});

  /// Escuchas contadas (filas de `reproducciones`) y el id de la última.
  final int escuchas;
  final int ultimaEscucha;

  /// Cuántos me gusta hay y la fecha (segundos) del último puesto.
  final int meGusta;
  final double ultimoMeGusta;

  /// Saltos anotados por el recomendador (suma de todos).
  final int saltos;

  Map<String, dynamic> aJson() => {
        'escuchas': escuchas,
        'ultima_escucha': ultimaEscucha,
        'me_gusta': meGusta,
        'ultimo_me_gusta': ultimoMeGusta,
        'saltos': saltos,
      };

  static HuellaGustos? deJson(Object? j) {
    if (j is! Map) return null;
    int n(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
    final u = j['ultimo_me_gusta'];
    return HuellaGustos(
      escuchas: n(j['escuchas']),
      ultimaEscucha: n(j['ultima_escucha']),
      meGusta: n(j['me_gusta']),
      ultimoMeGusta: u is num ? u.toDouble() : double.tryParse('${u ?? ''}') ?? 0,
      saltos: n(j['saltos']),
    );
  }

  /// Un número que cambia cuando cambia el gusto: sirve de semilla para barajar distinto cada vez.
  int get variante => escuchas * 31 + meGusta * 17 + saltos * 7 + ultimoMeGusta.floor();

  /// La huella de ahora. Nunca falla: sin base (o con error) devuelve ceros.
  static Future<HuellaGustos> leer(Coleccion c) async {
    var escuchas = 0, ultima = 0, gustan = 0, saltos = 0;
    var ultimoGusta = 0.0;
    try {
      final f = (await c.db.rawQuery('SELECT MAX(id) m, COUNT(*) n FROM reproducciones')).first;
      escuchas = (f['n'] as num?)?.toInt() ?? 0;
      ultima = (f['m'] as num?)?.toInt() ?? 0;
    } catch (_) {}
    try {
      final f = (await c.db.rawQuery('SELECT COUNT(*) n, MAX(fecha) u FROM me_gusta')).first;
      gustan = (f['n'] as num?)?.toInt() ?? 0;
      ultimoGusta = (f['u'] as num?)?.toDouble() ?? 0;
    } catch (_) {}
    try {
      saltos = totalSaltos(await c.estado('saltos'));
    } catch (_) {}
    return HuellaGustos(
        escuchas: escuchas, ultimaEscucha: ultima, meGusta: gustan, ultimoMeGusta: ultimoGusta, saltos: saltos);
  }

  /// Suma de los saltos guardados por el recomendador (estado «saltos»).
  static int totalSaltos(Object? guardado) {
    if (guardado is! Map) return 0;
    var total = 0;
    final s = guardado['canciones'];
    if (s is Map) {
      for (final v in s.values) {
        if (v is num && v > 0) total += v.toInt();
      }
    }
    // lo saltado hoy cuenta aunque la canción ya se haya perdonado
    final h = guardado['hoy'];
    if (h is Map && h['ids'] is List) total += (h['ids'] as List).length;
    return total;
  }
}

class FrescuraGustos {
  FrescuraGustos._();

  /// Con tantas escuchas nuevas se rehace.
  static const escuchasParaRehacer = 8;

  /// Con tantos saltos nuevos se rehace.
  static const saltosParaRehacer = 3;

  /// Pasado este tiempo, cualquier cambio (una escucha, un salto) basta.
  static const viejo = Duration(hours: 3);

  /// Entre dos armados seguidos pasa al menos esto (no se pide la radio a cada rato).
  static const pausa = Duration(minutes: 5);

  /// Los id de contexto que están sonando ahora (lo pone la pantalla, que conoce el reproductor). Una lista
  /// que suena no cambia bajo los pies: se rehace cuando deja de sonar.
  static Set<String> Function() enUso = () => const {};

  /// ¿Está sonando alguno de [ids]? Nunca falla.
  static bool sonando(Iterable<String> ids) {
    try {
      final u = enUso();
      return ids.any(u.contains);
    } catch (_) {
      return false;
    }
  }

  /// ¿Hay que rehacer lo guardado? Puro: recibe lo guardado ([dia], [huella], [cuando] en ms) y lo de ahora.
  ///
  ///  * otro día, o sin huella (algo armado con la versión anterior): sí;
  ///  * menos de [pausa] desde el último armado: no (salvo otro día);
  ///  * historial borrado (menos escuchas que antes): sí;
  ///  * un me gusta nuevo o quitado: sí;
  ///  * [escuchasParaRehacer] escuchas nuevas o [saltosParaRehacer] saltos nuevos: sí;
  ///  * con más de [viejo] de antigüedad, cualquier escucha o salto nuevo: sí.
  static bool hayQueRehacer({
    required String? dia,
    required HuellaGustos? huella,
    required int? cuando,
    required String hoy,
    required HuellaGustos ahora,
    required DateTime momento,
  }) {
    if (dia != hoy) return true;
    if (huella == null) return true;
    final edad = cuando == null ? null : momento.difference(DateTime.fromMillisecondsSinceEpoch(cuando));
    if (edad != null && edad >= Duration.zero && edad < pausa) return false;
    final nuevas = ahora.escuchas - huella.escuchas;
    if (nuevas < 0 || ahora.ultimaEscucha < huella.ultimaEscucha) return true;
    if (ahora.meGusta != huella.meGusta || ahora.ultimoMeGusta != huella.ultimoMeGusta) return true;
    final saltos = ahora.saltos - huella.saltos;
    if (nuevas >= escuchasParaRehacer || saltos >= saltosParaRehacer) return true;
    final cambio = nuevas > 0 || saltos != 0 || ahora.ultimaEscucha != huella.ultimaEscucha;
    return cambio && (edad == null || edad >= viejo);
  }

  /// Lo mismo leyendo lo guardado con las claves de siempre (`dia`, `huella`, `cuando`).
  static bool hayQueRehacerGuardado(Object? guardado, HuellaGustos ahora, DateTime momento, String hoy) {
    if (guardado is! Map) return true;
    final c = guardado['cuando'];
    return hayQueRehacer(
      dia: guardado['dia'] is String ? guardado['dia'] as String : null,
      huella: HuellaGustos.deJson(guardado['huella']),
      cuando: c is num ? c.toInt() : null,
      hoy: hoy,
      ahora: ahora,
      momento: momento,
    );
  }
}
