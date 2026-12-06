// Logros de la comunidad (nucleo/logros.dart + logros_vigia.dart + la página de logros): los concede el
// servidor (supabase/logros_sociales.sql), la app nunca los desbloquea sola, llegan con aviso una sola vez,
// se guardan, nunca bajan y el vigía los pregunta como mucho cada 10 minutos (salvo al abrir la página).
import 'package:caudal/nucleo/logros.dart';
import 'package:caudal/nucleo/logros_dibujos.dart';
import 'package:caudal/nucleo/logros_vigia.dart';
import 'package:caudal/nucleo/nube.dart';
import 'package:caudal/ui/paginas/logros_pagina.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _sociales = [
  'soc_amigo_1', 'soc_amigos_10', 'soc_historia_1', 'soc_historia_10', 'soc_historia_50', //
  'soc_comparte_3', 'soc_comparte_7', 'soc_nota_20', 'soc_encuesta_1', 'soc_mural_5',
];

Map<String, dynamic> _remoto(List<String> desb, [Map<String, int> c = const {}, int actual = 0]) => {
      'contadores': {for (final k in metricasSociales) k: c[k] ?? 0},
      'racha_compartir_actual': actual,
      'desbloqueados': {for (final (i, k) in desb.indexed) k: 1764000000 + i},
    };

class _NubeSocial extends Sesion {
  _NubeSocial(this.respuesta) : super('u1', 'a', 'r', DateTime.now().add(const Duration(hours: 1)));
  Object? respuesta;
  final llamadas = <String>[];

  @override
  Future<dynamic> rpc(String nombre, [Map<String, dynamic> parametros = const {}]) async {
    llamadas.add(nombre);
    if (nombre == 'logros_sociales_revisar') return respuesta;
    return null; // logros_guardar de una base que no contesta
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('catálogo de la comunidad completo, con dibujo y solo lo concede el servidor', () {
    expect([for (final l in catalogoLogros) if (l.categoria == 'social') l.id], _sociales);
    expect(categoriasLogros.map((c) => c.$1), contains('social'));
    for (final l in catalogoLogros) {
      expect(esLogroSocial(l.id), l.categoria == 'social', reason: l.id);
      if (l.categoria == 'social') {
        expect(metricasSociales, contains(l.metrica));
        expect(dibujosLogros[l.id], isNotNull);
      }
    }
    final lg = Logros.enMemoria();
    lg.sociales['amigos'] = 50; // aunque alguien toque lo guardado
    lg.sociales['historia_vistas'] = 999;
    expect(lg.revisar().where((l) => esLogroSocial(l.id)), isEmpty);
    expect(lg.desbloqueados.keys.where(esLogroSocial), isEmpty);
  });

  test('lo que llega del servidor: aviso una sola vez, nunca baja y se guarda', () {
    final lg = Logros.enMemoria();
    lg.mezclarSociales(_remoto(['soc_historia_1', 'soc_amigo_1'], {'amigos': 3, 'historias': 2}, 2));
    expect(lg.conseguido('soc_amigo_1') && lg.conseguido('soc_historia_1'), isTrue);
    expect(lg.valor('amigos'), 3);
    expect(lg.rachaCompartirActual, 2);
    lg.pendienteNube = false;
    expect(lg.tomarSocialesNuevos().map((l) => l.id), ['soc_amigo_1', 'soc_historia_1']); // orden del catálogo
    expect(lg.pendienteNube, isTrue);
    expect(lg.tomarSocialesNuevos(), isEmpty);
    lg.mezclarSociales(_remoto(['soc_amigo_1', 'soc_historia_1'], {'amigos': 1}));
    expect(lg.tomarSocialesNuevos(), isEmpty);
    expect(lg.valor('amigos'), 3);
    // también por la sincronización normal (logros_guardar / logros_mios)
    lg.mezclar({'contadores': {}, 'desbloqueados': {'soc_encuesta_1': 1764000000, 'primera_nota': 1764000000}});
    expect(lg.tomarSocialesNuevos().map((l) => l.id), ['soc_encuesta_1']);
    // basura: se ignora
    lg.mezclarSociales(null);
    lg.mezclarSociales({'desbloqueados': {'soc_inventado': 1}, 'contadores': 'x'});
    expect(lg.desbloqueados.containsKey('soc_inventado'), isFalse);
    // viaja en lo guardado
    final otra = Logros.enMemoria()..cargarDe(lg.datos());
    expect(otra.valor('amigos'), 3);
    expect(otra.conseguido('soc_encuesta_1'), isTrue);
    expect(otra.rachaCompartirActual, lg.rachaCompartirActual);
  });

  test('el vigía pregunta como mucho cada 10 minutos y avisa', () async {
    var ahora = DateTime(2026, 12, 5, 12);
    final nube = _NubeSocial(_remoto(['soc_amigo_1'], {'amigos': 1}));
    final avisados = <String>[];
    final lg = Logros.enMemoria();
    final v = VigiaLogros(
      logros: lg,
      reproductor: ValueNotifier(0),
      suena: () => false,
      actual: () => null,
      sesion: nube,
      alConseguir: (n) => avisados.addAll(n.map((l) => l.id)),
      reloj: () => ahora,
    )..iniciar(importar: false);
    addTearDown(v.detener);
    await v.sincronizar();
    expect(nube.llamadas.where((n) => n == 'logros_sociales_revisar'), hasLength(1));
    expect(avisados, ['soc_amigo_1']);
    ahora = ahora.add(const Duration(minutes: 3));
    await v.sincronizar();
    expect(nube.llamadas.where((n) => n == 'logros_sociales_revisar'), hasLength(1));
    await v.revisarSociales(forzar: true); // al abrir la página de logros
    expect(nube.llamadas.where((n) => n == 'logros_sociales_revisar'), hasLength(2));
    ahora = ahora.add(const Duration(minutes: 11));
    nube.respuesta = _remoto(['soc_amigo_1', 'soc_comparte_3'], {'amigos': 1, 'racha_compartir': 3}, 3);
    await v.sincronizar();
    expect(avisados, ['soc_amigo_1', 'soc_comparte_3']);
    // una base sin logros_sociales.sql no rompe nada
    nube.respuesta = null;
    ahora = ahora.add(const Duration(minutes: 11));
    await v.sincronizar();
    expect(avisados, hasLength(2));
  });

  testWidgets('la página explica la comunidad y cuenta en personas y días', (t) async {
    t.view.physicalSize = const Size(900, 3000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final lg = Logros.enMemoria()
      ..mezclarSociales(_remoto(['soc_comparte_3'], {'racha_compartir': 3, 'historia_vistas': 12}, 3));
    await t.pumpWidget(MaterialApp(theme: temaCaudal(), home: LogrosPagina(logros: lg)));
    await t.pump();
    await t.scrollUntilVisible(find.text('EN LA COMUNIDAD'), 300);
    expect(find.textContaining('Llevas 3 días seguidos compartiendo'), findsOneWidget);
    await t.scrollUntilVisible(find.text('12 de 50 personas'), 300);
    expect(find.text('12 de 50 personas'), findsOneWidget);
    expect(find.text('3 de 7 días'), findsOneWidget);
  });
}
