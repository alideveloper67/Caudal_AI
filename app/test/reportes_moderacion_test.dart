// Revisión de lo reportado (nucleo/moderacion_reportes.dart y ui/paginas/reportes_moderacion_pagina.dart):
// fondos de perfil propios (dueños de Caudal) e historias destacadas (módulo «Revisión de música").
import 'package:caudal/nucleo/moderacion_reportes.dart';
import 'package:caudal/nucleo/nube.dart';
import 'package:caudal/ui/paginas/reportes_moderacion_pagina.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Servidor {
  _Servidor(this.respuestas);
  final Map<String, Object? Function(Map<String, dynamic>)> respuestas;
  final llamadas = <(String, Map<String, dynamic>)>[];

  Future<dynamic> llamar(String nombre, Map<String, dynamic> p) async {
    llamadas.add((nombre, p));
    final r = respuestas[nombre];
    if (r == null) throw const ErrorNube('no existe esa función');
    final v = r(p);
    if (v is Exception) throw v;
    return v;
  }

  ReportesApi get api => ReportesApi(llamar);
}

const _fondos = [
  {'usuario': 'dona', 'url': 'u1/fondo_animado.gif', 'cambio': '2026-12-01T10:00:00Z', 'reportes': 3,
    'motivos': ['feo', '', 'Feo', 'no es apropiado', 'molesta', 'otro más']},
  {'usuario': 'beto', 'url': null, 'cambio': null, 'reportes': 1, 'motivos': ['']},
  {'usuario': ''},
  7,
];

Map<String, dynamic> _destacada(int id, {bool retirada = true}) => {
      'id': id, 'historia': 40 + id, 'estilo': 'cosmos', 'inicio': 10, 'texto': 'Mi verano', 'emoji': null,
      'letra': [[0, 'la la']], 'creado': '2026-12-01T10:00:00Z', 'vence': null, 'destacada': true,
      'cancion': {'video_id': 'v$id', 'titulo': 'Canción $id', 'artista': 'Artista', 'miniatura': ''},
      'usuario': 'dona', 'retirada': retirada, 'reportes': retirada ? 3 : 1, 'motivos': retirada ? ['feo'] : <String>[],
    };

Widget _app(Widget hijo) => MaterialApp(theme: temaCaudal(), home: hijo);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('los modelos se limpian', () {
    final f = FondoReportado.lista(_fondos);
    expect(f.length, 2);
    expect(f[0].oculto, isTrue);
    expect(f[0].motivos, ['feo', 'no es apropiado', 'molesta', 'otro más'], reason: 'sin vacíos ni repetidos');
    expect(f[0].fondo!.propio, isTrue);
    expect(f[0].fondo!.urlCompleta, isNotEmpty);
    expect(f[1].oculto, isFalse);
    expect(f[1].fondo, isNull, reason: 'ya no tiene GIF');
    expect(f[1].motivos, isEmpty);
    expect(FondoReportado.lista(null), isEmpty);

    final d = DestacadaReportada.lista([_destacada(5), {'id': 0}, 'x']);
    expect(d.length, 1);
    expect(d[0].id, 5);
    expect(d[0].historia.destacada, isTrue);
    expect(d[0].historia.estilo, 'cosmos');
    expect(d[0].usuario, 'dona');
    expect(d[0].retirada, isTrue);
    expect(d[0].reportes, 3);
  });

  test('la API llama con los parámetros del servidor', () async {
    final s = _Servidor({
      'revisar_fondo_perfil': (_) => true,
      'destacadas_moderar': (_) => true,
    });
    await s.api.revisarFondo(' Dona ', mantener: true);
    expect(s.llamadas.last.$1, 'revisar_fondo_perfil');
    expect(s.llamadas.last.$2, {'p_usuario': 'dona', 'p_aprobar': true});
    await s.api.moderarDestacada(5, mantener: false);
    expect(s.llamadas.last.$2, {'p_item': 5, 'p_retirar': true});
    await s.api.moderarDestacada(5, mantener: true);
    expect(s.llamadas.last.$2, {'p_item': 5, 'p_retirar': false});
  });

  testWidgets('fondos: se ven, se mantienen con confirmación y salen de la lista', (t) async {
    await t.binding.setSurfaceSize(const Size(420, 1000));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final s = _Servidor({'fondos_reportados': (_) => _fondos, 'revisar_fondo_perfil': (_) => true});
    await t.pumpWidget(_app(ReportesModeracionPagina(tipo: TipoReportes.fondos, api: s.api)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(find.text('Fondos de perfil reportados'), findsOneWidget);
    expect(find.text('@dona'), findsOneWidget);
    expect(find.text('Lo reportaron 3 personas'), findsOneWidget);
    expect(find.text('Lo reportó 1 persona'), findsOneWidget);
    expect(find.text('Oculto hasta que decidas'), findsOneWidget);
    expect(find.text('“feo”'), findsOneWidget);
    expect(find.text('y 1 motivos más'), findsOneWidget);
    expect(find.text('Ya no tiene fondo propio'), findsOneWidget);
    expect(find.text('No escribieron un motivo.'), findsOneWidget);

    // cancelar no llama a nada
    await t.tap(find.text('Mantener').first);
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Mantener el fondo de @dona'), findsOneWidget);
    await t.tap(find.text('Cancelar'));
    await t.pump(const Duration(milliseconds: 400));
    expect(s.llamadas.where((l) => l.$1 == 'revisar_fondo_perfil'), isEmpty);

    await t.tap(find.text('Mantener').first);
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('Mantener').last);
    await t.pump(const Duration(milliseconds: 400));
    expect(s.llamadas.last.$2, {'p_usuario': 'dona', 'p_aprobar': true});
    expect(find.text('@dona'), findsNothing);
    expect(find.text('Listo: el fondo de @dona se queda.'), findsOneWidget);
    expect(find.text('@beto'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('destacadas: quitar con confirmación; un error se dice tal cual y no la saca', (t) async {
    await t.binding.setSurfaceSize(const Size(420, 1000));
    addTearDown(() => t.binding.setSurfaceSize(null));
    var falla = true;
    final s = _Servidor({
      'destacadas_reportadas': (_) => [_destacada(5), _destacada(6, retirada: false)],
      'destacadas_moderar': (_) => falla ? const ErrorNube('Esa historia ya no está.') : true,
    });
    await t.pumpWidget(_app(ReportesModeracionPagina(tipo: TipoReportes.destacadas, api: s.api)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(find.text('Historias destacadas reportadas'), findsOneWidget);
    expect(find.text('Todavía se ve'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Historia de @dona')), findsNWidgets(2));

    Future<void> quitarPrimera() async {
      await t.tap(find.text('Quitar').first);
      await t.pump(const Duration(milliseconds: 400));
      expect(find.text('Quitar esta historia'), findsOneWidget);
      await t.tap(find.text('Quitar').last);
      await t.pump(const Duration(milliseconds: 400));
    }

    await quitarPrimera();
    expect(s.llamadas.last.$2, {'p_item': 5, 'p_retirar': true});
    expect(find.text('Esa historia ya no está.'), findsOneWidget);
    expect(find.byKey(const ValueKey('destacada_5')), findsOneWidget, reason: 'si falla, sigue en la lista');

    falla = false;
    await t.pump(const Duration(seconds: 5));
    await quitarPrimera();
    expect(find.byKey(const ValueKey('destacada_5')), findsNothing);
    expect(find.byKey(const ValueKey('destacada_6')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('sin nada que revisar, y sin permiso, un aviso legible', (t) async {
    final vacio = _Servidor({'destacadas_reportadas': (_) => <Object?>[]});
    await t.pumpWidget(_app(ReportesModeracionPagina(tipo: TipoReportes.destacadas, api: vacio.api)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(find.text('Nada que revisar'), findsOneWidget);

    final sinPermiso = _Servidor({'fondos_reportados': (_) => const ErrorNube('Solo el equipo de Caudal puede ver esto.')});
    await t.pumpWidget(_app(ReportesModeracionPagina(key: UniqueKey(), tipo: TipoReportes.fondos, api: sinPermiso.api)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(find.text('Solo el equipo de Caudal puede ver esto.'), findsOneWidget);
  });
}
