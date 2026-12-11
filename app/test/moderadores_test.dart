// Moderación por módulos (supabase/moderadores_modulos.sql): lo que contesta el servidor limpio, el respaldo
// con servidores viejos, los avisos que se dicen tal cual y el panel «Moderadores» de los dueños.
import 'package:caudal/nucleo/nube.dart';
import 'package:caudal/nucleo/social.dart';
import 'package:caudal/ui/paginas/moderacion_pagina.dart';
import 'package:caudal/ui/paginas/moderadores_pagina.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Nube extends Sesion {
  _Nube(this.respuestas) : super('u1', 'a', 'r', DateTime.now().add(const Duration(hours: 1)));
  final Map<String, Object? Function(Map<String, dynamic>)> respuestas;
  final llamadas = <(String, Map<String, dynamic>)>[];

  @override
  Future<dynamic> rpc(String nombre, [Map<String, dynamic> parametros = const {}]) async {
    llamadas.add((nombre, parametros));
    final r = respuestas[nombre];
    if (r == null) throw const ErrorNube('no existe esa función');
    final v = r(parametros);
    if (v is Exception) throw v;
    return v;
  }
}

/// La última llamada fue [fn] con [p] (los mapas no se comparan dentro de un registro).
void _llamo(_Nube n, String fn, Map<String, Object?> p) {
  expect(n.llamadas.last.$1, fn);
  expect(n.llamadas.last.$2, p);
}

const _lista = [
  {'usuario': 'aliceo', 'nombre': 'Ali', 'foto_url': '', 'modulos': ['revision'], 'creado': '2026-01-01', 'dueno': true},
  {'usuario': 'bea', 'nombre': 'Bea', 'foto_url': '', 'modulos': ['grupos'], 'creado': '2026-02-01', 'dueno': false},
];

Widget _app(Widget hijo) => MaterialApp(theme: temaCaudal(), home: hijo);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('MiModeracion se limpia y el dueño tiene todo', () {
    final m = MiModeracion.desde({'dueno': false, 'modulos': ['retos', 'raro', 'grupos', 'retos']});
    expect(m.modulos, ['grupos', 'retos']);
    expect(m.tiene('grupos'), isTrue);
    expect(m.tiene('revision'), isFalse);
    expect(m.modera, isTrue);
    final d = MiModeracion.desde({'dueno': true, 'modulos': []});
    expect(d.modulos, ModuloModeracion.claves);
    expect(d.tiene('mascotas'), isTrue);
    expect(MiModeracion.desde(null).modera, isFalse);
    expect(MiModeracion.desde({'modulos': 'revision'}).modera, isFalse);
  });

  test('Moderador se limpia', () {
    final l = Moderador.lista([..._lista, 3, {'usuario': 'cami', 'nombre': ' ', 'modulos': null}]);
    expect(l.length, 3);
    expect(l[0].dueno, isTrue);
    expect(l[0].modulos, ModuloModeracion.claves);
    expect(l[1].modulos, ['grupos']);
    expect(l[1].creado, isNotNull);
    expect(l[2].nombre, 'cami');
    expect(l[2].modulos, isEmpty);
    expect(Moderador.lista(null), isEmpty);
  });

  test('catálogo de módulos con nombre y descripción', () {
    expect(ModuloModeracion.claves, ['revision', 'grupos', 'mascotas', 'retos']);
    for (final m in ModuloModeracion.todos) {
      expect(m.nombre, isNotEmpty);
      expect(m.descripcion, isNotEmpty);
      expect(m.queHace, isNotEmpty);
    }
    expect(ModuloModeracion.de('revision')!.nombre, 'Revisión de música');
    expect(ModuloModeracion.de('x'), isNull);
    expect(Social.usuarioLimpio('  @@Bea '), 'bea');
  });

  test('miModeracion: servidor nuevo, viejo y sin red', () async {
    final nuevo = Social(_Nube({'mi_moderacion': (_) => {'dueno': false, 'modulos': ['mascotas']}}));
    expect((await nuevo.miModeracion()).modulos, ['mascotas']);
    // servidor sin mi_moderacion: un moderador de antes puede con todo
    final viejo = Social(_Nube({'soy_moderador': (_) => true}));
    expect((await viejo.miModeracion()).modulos, ModuloModeracion.claves);
    final nadie = Social(_Nube({}));
    expect((await nadie.miModeracion()).modera, isFalse);
  });

  test('poner y quitar mandan el usuario limpio y solo módulos conocidos', () async {
    final n = _Nube({'moderador_poner': (_) => _lista, 'moderador_quitar': (_) => [_lista.first]});
    final s = Social(n);
    final l = await s.moderadorPoner(' @Bea', ['retos', 'nada', 'revision']);
    expect(l.length, 2);
    _llamo(n, 'moderador_poner', {'p_usuario': 'bea', 'p_modulos': ['revision', 'retos']});
    expect((await s.moderadorQuitar('bea')).length, 1);
    _llamo(n, 'moderador_quitar', {'p_usuario': 'bea'});
  });

  test('los avisos del panel se dicen tal cual', () {
    expect(Nube.mensajeDirecto('{"code":"P0001","message":"No existe la cuenta @zz."}'), 'No existe la cuenta @zz.');
    expect(Nube.mensajeDirecto('{"message":"Solo los dueños de Caudal pueden nombrar moderadores."}'),
        'Solo los dueños de Caudal pueden nombrar moderadores.');
    expect(Nube.mensajeDirecto('{"message":"otra cosa"}'), isNull);
    expect(Nube.mensajeDirecto('no es json'), isNull);
  });

  testWidgets('panel Moderadores: lista, dueño bloqueado, cambiar módulos y quitar', (t) async {
    var lista = <Object?>[..._lista];
    final n = _Nube({
      'moderadores_lista': (_) => lista,
      'moderador_poner': (p) {
        lista = [_lista.first, {..._lista.last, 'modulos': p['p_modulos']}];
        return lista;
      },
      'moderador_quitar': (_) {
        lista = [_lista.first];
        return lista;
      },
    });
    await t.binding.setSurfaceSize(const Size(500, 1000));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(_app(ModeradoresPagina(social: Social(n))));
    await t.pumpAndSettle();
    expect(find.text('@aliceo'), findsOneWidget);
    expect(find.text('@bea'), findsOneWidget);
    expect(find.text('Dueño'), findsOneWidget);
    expect(find.text('Añadir moderador'), findsOneWidget);

    // el dueño: todo encendido y bloqueado, sin botones
    await t.tap(find.text('@aliceo'));
    await t.pumpAndSettle();
    expect(find.textContaining('no se le pueden quitar'), findsOneWidget);
    expect(find.text('Guardar'), findsNothing);
    final interruptores = t.widgetList<SwitchListTile>(find.byType(SwitchListTile)).toList();
    expect(interruptores.length, 3, reason: 'el Reto de DJ ya no se ofrece');
    expect(find.text('Retos DJ'), findsNothing);
    expect(interruptores.every((s) => s.value && s.onChanged == null), isTrue);
    await t.pageBack();
    await t.pumpAndSettle();

    // Bea: se le añade «Mascotitas»
    await t.tap(find.text('@bea'));
    await t.pumpAndSettle();
    await t.tap(find.text('Mascotitas'));
    await t.pump();
    await t.tap(find.text('Guardar'));
    await t.pumpAndSettle();
    _llamo(n, 'moderador_poner', {'p_usuario': 'bea', 'p_modulos': ['grupos', 'mascotas']});
    expect(find.text('Mascotitas'), findsNWidgets(2)); // su chip y el del dueño

    // quitarla (con confirmación)
    await t.tap(find.text('@bea'));
    await t.pumpAndSettle();
    await t.tap(find.text('Quitar moderador'));
    await t.pumpAndSettle();
    expect(find.text('¿Quitar a @bea?'), findsOneWidget);
    await t.tap(find.widgetWithText(FilledButton, 'Quitar moderador'));
    await t.pumpAndSettle();
    expect(n.llamadas.last.$1, 'moderador_quitar');
    expect(find.text('@bea'), findsNothing);
  });

  testWidgets('añadir moderador: buscar la cuenta, elegir módulos y error legible', (t) async {
    final n = _Nube({
      'moderadores_lista': (_) => <Object?>[],
      'buscar_persona': (p) => p['p_usuario'] == 'cami'
          ? [{'id': 'c1', 'usuario': 'cami', 'nombre': 'Cami', 'foto_url': '', 'relacion': 'ninguna'}]
          : <Object?>[],
      'moderador_poner': (_) => const ErrorNube('No existe la cuenta @cami.'),
    });
    await t.binding.setSurfaceSize(const Size(500, 1000));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(_app(ModeradoresPagina(social: Social(n))));
    await t.pumpAndSettle();
    expect(find.text('Todavía no hay moderadores'), findsOneWidget);
    await t.tap(find.text('Añadir moderador'));
    await t.pumpAndSettle();

    await t.enterText(find.byType(TextField), 'nadie');
    await t.tap(find.text('Buscar'));
    await t.pumpAndSettle();
    expect(find.textContaining('No hay ninguna cuenta con el usuario @nadie'), findsOneWidget);

    await t.enterText(find.byType(TextField), '@Cami');
    await t.tap(find.text('Buscar'));
    await t.pumpAndSettle();
    expect(find.text('@cami'), findsOneWidget);
    final guardar = find.widgetWithText(FilledButton, 'Guardar');
    expect(t.widget<FilledButton>(guardar).onPressed, isNull); // sin módulos no se guarda
    await t.tap(find.text('Revisión de música'));
    await t.pump();
    await t.tap(guardar);
    await t.pumpAndSettle();
    _llamo(n, 'moderador_poner', {'p_usuario': 'cami', 'p_modulos': ['revision']});
    expect(find.text('No existe la cuenta @cami.'), findsOneWidget);
  });

  testWidgets('página Moderación: solo los módulos que tiene', (t) async {
    await t.binding.setSurfaceSize(const Size(500, 1200));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final n = _Nube({'mi_moderacion': (_) => {'dueno': false, 'modulos': ['revision', 'retos']}});
    await t.pumpWidget(_app(ModeracionPagina(social: Social(n))));
    await t.pumpAndSettle();
    expect(find.text('Revisión de música'), findsOneWidget);
    expect(find.text('Abrir Revisión de música'), findsOneWidget);
    // el Reto de DJ se retiró de Caudal: aunque lo tenga guardado, ya no se enseña
    expect(find.text('Retos DJ'), findsNothing);
    expect(find.text('Abrir Reto de DJ'), findsNothing);
    expect(find.textContaining('todavía no está en la app'), findsNothing);
    expect(find.text('Moderadores'), findsNothing);
    expect(find.textContaining('No tienes: Grupos, Mascotitas.'), findsOneWidget);
    // con «Revisión de música», las historias destacadas reportadas; los fondos, solo los dueños
    expect(find.text('Historias destacadas reportadas'), findsOneWidget);
    expect(find.text('Fondos de perfil reportados'), findsNothing);

    final soloRetos = _Nube({'mi_moderacion': (_) => {'dueno': false, 'modulos': ['retos']}});
    await t.pumpWidget(_app(ModeracionPagina(key: UniqueKey(), social: Social(soloRetos))));
    await t.pumpAndSettle();
    expect(find.text('No tienes nada que moderar'), findsOneWidget);

    final dueno = _Nube({'mi_moderacion': (_) => {'dueno': true, 'modulos': []}});
    await t.pumpWidget(_app(ModeracionPagina(key: UniqueKey(), social: Social(dueno))));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.text('Fondos de perfil reportados'), 300);
    expect(find.text('Fondos de perfil reportados'), findsOneWidget);
    expect(find.text('Retos DJ'), findsNothing);
    expect(ModuloModeracion.vigentes.map((m) => m.clave), ['revision', 'grupos', 'mascotas']);

    final nadie = _Nube({'mi_moderacion': (_) => {'dueno': false, 'modulos': []}});
    await t.pumpWidget(_app(ModeracionPagina(key: UniqueKey(), social: Social(nadie))));
    await t.pumpAndSettle();
    expect(find.text('No tienes nada que moderar'), findsOneWidget);
  });
}
