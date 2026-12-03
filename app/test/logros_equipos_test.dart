// Logros entre equipos (02/12/2026): lo de la PC y el teléfono se SUMA (antes la nube se quedaba con el
// mayor), «Dos mundos» se puede conseguir y la app sigue subiendo con la nube vieja (sin aportes).
import 'package:caudal/nucleo/logros.dart';
import 'package:caudal/nucleo/nube.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// La nube de mentira: suma los aportes por equipo como supabase/logros.sql.
class _Nube extends Sesion {
  _Nube({this.conAportes = true}) : super('u1', 'a', 'r', DateTime.now().add(const Duration(hours: 1)));
  final bool conAportes;
  final contadores = <String, int>{};
  final plataformas = <String>{};
  final equipos = <String, Map<String, int>>{};
  final llamadas = <Map<String, dynamic>>[];

  @override
  Future<dynamic> rpc(String nombre, [Map<String, dynamic> p = const {}]) async {
    llamadas.add(Map.of(p));
    if (p.containsKey('p_equipo') && !conAportes) throw const SinConexion();
    for (final e in (p['p_contadores'] as Map).entries) {
      final v = (e.value as num).toInt();
      if (v > (contadores['${e.key}'] ?? 0)) contadores['${e.key}'] = v;
    }
    plataformas.addAll([for (final x in p['p_plataformas'] as List) '$x']);
    if (p['p_equipo'] != null) {
      final previo = equipos.putIfAbsent('${p['p_equipo']}', () => {});
      for (final e in ((p['p_aporte'] as Map)['c'] as Map).entries) {
        final v = (e.value as num).toInt();
        if (v > (previo['${e.key}'] ?? 0)) previo['${e.key}'] = v;
      }
    }
    final tot = Map.of(contadores);
    if (conAportes) {
      for (final k in aditivosLogros) {
        final suma = equipos.values.fold<int>(0, (a, e) => a + (e[k] ?? 0));
        if (suma > (tot[k] ?? 0)) tot[k] = suma;
      }
    }
    return {'contadores': tot, 'plataformas': plataformas.toList(), 'aportes': conAportes};
  }
}

void main() {
  final hoy = DateTime(2026, 12, 1, 12);

  test('cada equipo tiene su identificador y su aporte viaja a la nube', () {
    final l = Logros.enMemoria(reloj: () => hoy);
    expect(l.equipo.length, greaterThanOrEqualTo(8));
    l.anotarSegundos(90);
    final d = l.paraNube();
    expect(d['p_equipo'], l.equipo);
    expect((d['p_aporte'] as Map)['c']['segundos'], 90);
    expect((d['p_aporte'] as Map)['d'], {'2026-12-01': 90});
    final copia = Logros.enMemoria(reloj: () => hoy)..cargarDe(l.datos());
    expect(copia.equipo, l.equipo);
    expect(copia.propios['segundos'], 90);
  });

  test('la plataforma nueva pide subir ya («Dos mundos» no espera a escuchar algo)', () {
    expect(Logros.enMemoria().pendienteNube, isTrue);
  });

  test('lo de la PC y el teléfono se suma y se consigue «Dos mundos»', () async {
    final nube = _Nube();
    final tel = Logros.enMemoria(plataforma: 'android', reloj: () => hoy);
    final pc = Logros.enMemoria(plataforma: 'windows', reloj: () => hoy);
    tel.anotarSegundos(2 * 3600);
    pc.anotarSegundos(3 * 3600);
    expect(await tel.sincronizar(nube), isTrue);
    expect(await pc.sincronizar(nube), isTrue);
    expect(await tel.sincronizar(nube), isTrue);
    expect(tel.valor('horas'), 5, reason: 'antes se quedaba en 3 h (el mayor)');
    expect(tel.valor('dispositivos'), 2);
    expect(tel.revisar().map((x) => x.id), contains('dos_mundos'));
  });

  test('lo escuchado mientras responde la red no se pierde ni se cuenta dos veces', () async {
    final nube = _Nube();
    final l = Logros.enMemoria(reloj: () => hoy);
    l.anotarSegundos(600);
    final datos = l.paraNube();
    l.anotarSegundos(120);
    final r = await nube.rpc('logros_guardar', datos);
    l.mezclar(r, enviado: (datos['p_aporte'] as Map)['c'] as Map);
    expect(l.contadores['segundos'], 720);
    for (var i = 0; i < 3; i++) {
      await l.sincronizar(nube);
    }
    expect(l.contadores['segundos'], 720);
  });

  test('con la nube vieja (sin aportes) sigue subiendo como antes', () async {
    final nube = _Nube(conAportes: false);
    final l = Logros.enMemoria(plataforma: 'android', reloj: () => hoy)..anotarSegundos(400);
    expect(await l.sincronizar(nube), isTrue);
    expect(nube.llamadas.last.containsKey('p_equipo'), isFalse);
    expect(nube.plataformas, contains('android'));
    expect(l.contadores['segundos'], 400);
  });

  test('en el navegador cuenta si es teléfono o computadora', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(plataformaLogros('web', web: true), 'web_movil');
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(plataformaLogros('web', web: true), 'web_pc');
    debugDefaultTargetPlatformOverride = null;
    expect(plataformaLogros('android', web: false), 'android');
    final l = Logros.enMemoria(plataforma: 'windows')..mezclar({'plataformas': ['web_movil']});
    expect(l.valor('dispositivos'), 2);
    final m = Logros.enMemoria(plataforma: 'windows')..mezclar({'plataformas': ['web_pc']});
    expect(m.valor('dispositivos'), 1, reason: 'dos computadoras no son dos mundos');
  });

  test('canciones de noche y salas también son aportes', () {
    final l = Logros.enMemoria(reloj: () => DateTime(2026, 12, 1, 3));
    l.anotarCancion('c1', ['x']);
    l.anotarSala('ABC|1', conAmigos: true, soyAnfitrion: true);
    expect(l.propios, {'segundos': 0, 'noche': 1, 'manana': 0, 'juntos': 1, 'anfitrion': 1});
  });
}
