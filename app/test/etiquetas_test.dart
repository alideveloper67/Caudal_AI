import 'package:caudal/nucleo/historias.dart';
import 'package:caudal/nucleo/perfil_social.dart';
import 'package:caudal/nucleo/social.dart' show CancionFav, Contacto;
import 'package:caudal/ui/paginas/etiquetar_amigos.dart';
import 'package:caudal/ui/paginas/historias_ui.dart';
import 'package:caudal/ui/paginas/perfil_social_ui.dart' show BurbujaNota;
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _cancion = {'video_id': 'abc123', 'titulo': 'Canción', 'artista': 'Artista', 'miniatura': ''};

const _etiquetas = [
  {'usuario': 'beto', 'nombre': 'Beto', 'foto_url': 'https://x/b.jpg'},
  {'usuario': 'caro', 'nombre': '', 'foto_url': ''},
];

Map<String, dynamic> _historia({Object? etiquetas, bool con = true}) => {
      'id': 5,
      'cancion': _cancion,
      'inicio': 10,
      'largo': 15,
      'texto': 'Con mis amigos',
      'estilo': 'aurora',
      'creado': DateTime.now().subtract(const Duration(hours: 1)).toUtc().toIso8601String(),
      'vence': DateTime.now().add(const Duration(hours: 23)).toUtc().toIso8601String(),
      'es_mia': false,
      if (con) 'etiquetas': etiquetas ?? _etiquetas,
    };

Map<String, dynamic> _nota({Object? etiquetas, bool con = true}) => {
      'id': 7,
      'cancion': _cancion,
      'texto': 'Hoy suena esto',
      'vence': DateTime.now().add(const Duration(hours: 5)).toUtc().toIso8601String(),
      'usuario': 'ana',
      'nombre': 'Ana',
      'foto_url': '',
      if (con) 'etiquetas': etiquetas ?? _etiquetas,
    };

List<Contacto> _amigos() => const [
      Contacto(id: '1', usuario: 'beto', nombre: 'Beto Pérez'),
      Contacto(id: '2', usuario: 'caro', nombre: 'Carolina Núñez'),
      Contacto(id: '3', usuario: 'dani', nombre: 'Dani'),
    ];

Widget _app(Widget hijo) => MaterialApp(
      theme: temaCaudal().copyWith(splashFactory: InkRipple.splashFactory),
      home: MediaQuery(
        data: const MediaQueryData(size: Size(412, 915), disableAnimations: true),
        child: hijo,
      ),
    );

/// Un botón que abre la hoja de etiquetar y guarda lo que devuelve.
class _Abridor extends StatelessWidget {
  const _Abridor({required this.cargar, required this.tope, required this.alVolver});
  final CargarAmigos cargar;
  final int tope;
  final ValueChanged<List<PersonaBreve>?> alVolver;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () async => alVolver(await elegirEtiquetas(context, elegidas: const [], tope: tope, cargar: cargar)),
            child: const Text('abrir'),
          ),
        ),
      );
}

void main() {
  group('modelos', () {
    test('una historia trae sus etiquetas (y sin el campo, ninguna)', () {
      final h = Historia.desde(_historia())!;
      expect([for (final p in h.etiquetas) p.usuario], ['beto', 'caro']);
      expect(h.etiquetas.first.nombre, 'Beto');
      expect(h.etiquetas.first.fotoUrl, 'https://x/b.jpg');
      expect(h.conVista().etiquetas.length, 2, reason: 'marcarla vista no las pierde');
      expect(Historia.desde(_historia(con: false))!.etiquetas, isEmpty);
      expect(Historia.desde(_historia(etiquetas: 'raro'))!.etiquetas, isEmpty);
      final rara = Historia.desde(_historia(etiquetas: [
        {'usuario': 'beto'},
        {'usuario': 'BETO'},
        {'nombre': 'sin usuario'},
        3,
        null,
      ]))!;
      expect([for (final p in rara.etiquetas) p.usuario], ['beto'], reason: 'sin repetidos ni basura');
    });

    test('una nota trae sus etiquetas (y sin el campo, ninguna)', () {
      final n = NotaMusical.desde(_nota())!;
      expect([for (final p in n.etiquetas) p.usuario], ['beto', 'caro']);
      expect(n.conMeGusta(true).etiquetas.length, 2, reason: 'el me gusta no las pierde');
      expect(NotaMusical.desde(_nota(con: false))!.etiquetas, isEmpty);
      expect(NotaMusical.desde(_nota(etiquetas: {'usuario': 'x'}))!.etiquetas, isEmpty);
    });

    test('limpiar y la frase', () {
      expect(Etiquetas.limpiar([' @Beto ', 'beto', '', 'caro', 'dani'], 2), ['beto', 'caro']);
      expect(Etiquetas.frase(const []), '');
      expect(Etiquetas.frase(const [PersonaBreve(usuario: 'beto')]), 'con @beto');
      expect(Etiquetas.frase(const [PersonaBreve(usuario: 'a'), PersonaBreve(usuario: 'b'), PersonaBreve(usuario: 'c')]),
          'con @a, @b y @c');
    });
  });

  group('publicar', () {
    late List<(String, Map<String, dynamic>)> llamadas;
    Future<dynamic> llamar(String n, Map<String, dynamic> p, Object? r) async {
      llamadas.add((n, p));
      return r;
    }

    setUp(() => llamadas = []);

    test('historia: p_etiquetas solo si hay alguna, limpias y hasta 10', () async {
      final api = HistoriasApi((n, p) => llamar(n, p, _historia()));
      final c = CancionFav.desde(_cancion)!;
      await api.publicar(cancion: c, inicio: 10);
      expect(llamadas.last.$2.containsKey('p_etiquetas'), isFalse);
      await api.publicar(cancion: c, inicio: 10, etiquetas: const []);
      expect(llamadas.last.$2.containsKey('p_etiquetas'), isFalse);
      final h = await api.publicar(cancion: c, inicio: 10, etiquetas: ['@Beto', 'beto', for (var i = 0; i < 20; i++) 'u$i']);
      final et = llamadas.last.$2['p_etiquetas'] as List;
      expect(et.length, 10);
      expect(et.take(2), ['beto', 'u0']);
      expect(h!.etiquetas.length, 2);
    });

    test('nota: p_etiquetas solo si hay alguna, limpias y hasta 5', () async {
      final api = PerfilSocialApi((n, p) => llamar(n, p, _nota()));
      final c = CancionFav.desde(_cancion)!;
      await api.publicarNota(c, 'hola');
      expect(llamadas.last.$2.containsKey('p_etiquetas'), isFalse);
      final n = await api.publicarNota(c, 'hola', etiquetas: ['caro', '@CARO', 'a', 'b', 'c', 'd', 'e']);
      expect(llamadas.last.$1, 'publicar_nota');
      expect(llamadas.last.$2['p_etiquetas'], ['caro', 'a', 'b', 'c', 'd']);
      expect(n!.etiquetas.length, 2);
    });
  });

  group('la hoja de etiquetar', () {
    testWidgets('busca sin tildes, respeta el tope con aviso y devuelve lo elegido', (t) async {
      List<PersonaBreve>? r;
      await t.pumpWidget(_app(_Abridor(cargar: () async => _amigos(), tope: 2, alVolver: (x) => r = x)));
      await t.tap(find.text('abrir'));
      await t.pumpAndSettle();
      expect(find.text('Etiquetar amigos'), findsOneWidget);
      expect(find.text('Beto Pérez'), findsOneWidget);
      expect(find.text('Listo (0)'), findsOneWidget);
      // buscador: «nunez» encuentra a Carolina Núñez
      await t.enterText(find.byType(TextField), 'nunez');
      await t.pump();
      expect(find.text('Beto Pérez'), findsNothing);
      expect(find.text('Carolina Núñez'), findsOneWidget);
      await t.tap(find.text('Carolina Núñez'));
      await t.pump();
      await t.enterText(find.byType(TextField), 'zzz');
      await t.pump();
      expect(find.textContaining('Ninguno de tus amigos coincide'), findsOneWidget);
      await t.enterText(find.byType(TextField), '');
      await t.pump();
      await t.tap(find.text('Beto Pérez'));
      await t.pump();
      expect(find.text('Listo (2)'), findsOneWidget);
      // el tercero no entra: aviso amable
      await t.tap(find.text('Dani'));
      await t.pump();
      expect(find.textContaining('el máximo'), findsOneWidget);
      expect(find.text('Listo (2)'), findsOneWidget);
      await t.tap(find.text('Listo (2)'));
      await t.pumpAndSettle();
      expect([for (final p in r!) p.usuario], ['caro', 'beto']);
      expect(r!.first.nombre, 'Carolina Núñez');
      expect(t.takeException(), isNull);
    });

    testWidgets('sin amigos explica que solo se etiqueta a amigos', (t) async {
      await t.pumpWidget(_app(_Abridor(cargar: () async => const [], tope: 5, alVolver: (_) {})));
      await t.tap(find.text('abrir'));
      await t.pumpAndSettle();
      expect(find.textContaining('Solo se puede etiquetar a amigos'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('el editor enseña chips quitables', (t) async {
      var lista = const [PersonaBreve(usuario: 'beto'), PersonaBreve(usuario: 'caro')];
      await t.pumpWidget(_app(Scaffold(
        body: StatefulBuilder(
          builder: (_, set) => EditorEtiquetas(
              etiquetas: lista, tope: 5, cargar: () async => _amigos(), alCambiar: (l) => set(() => lista = l)),
        ),
      )));
      expect(find.text('@beto'), findsOneWidget);
      expect(find.text('Etiquetar (2/5)'), findsOneWidget);
      await t.tap(find.byTooltip('Quitar a @beto'));
      await t.pump();
      expect(find.text('@beto'), findsNothing);
      expect([for (final p in lista) p.usuario], ['caro']);
    });
  });

  group('al ver', () {
    testWidgets('el visor enseña con quién está la historia', (t) async {
      final g = GrupoHistorias.desde({
        'usuario': 'ana',
        'nombre': 'Ana',
        'foto_url': '',
        'user_id': 'id_ana',
        'historias': [_historia()],
      })!;
      await t.pumpWidget(_app(VisorHistorias(grupos: [g], api: null, conSonido: false, conPaleta: false)));
      await t.pump();
      await t.pump();
      expect(find.byType(EtiquetasSobreHistoria), findsOneWidget);
      expect(find.text('@beto'), findsOneWidget);
      expect(find.text('@caro'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('sobre la historia: hasta 3 y «+N»; tocar avisa con el usuario', (t) async {
      final tocados = <String>[];
      var todas = 0;
      await t.pumpWidget(_app(Scaffold(
        backgroundColor: Colors.black,
        body: EtiquetasSobreHistoria(
          etiquetas: [for (final u in ['a', 'b', 'c', 'd', 'e']) PersonaBreve(usuario: u)],
          alTocar: tocados.add,
          alVerTodas: () => todas++,
        ),
      )));
      expect(find.text('@c'), findsOneWidget);
      expect(find.text('@d'), findsNothing);
      await t.tap(find.text('@b'));
      await t.tap(find.text('+2'));
      expect(tocados, ['b']);
      expect(todas, 1);
    });

    testWidgets('la nota: «con @x» en la burbuja y en la línea, tocables', (t) async {
      final tocados = <String>[];
      final n = NotaMusical.desde(_nota())!;
      await t.pumpWidget(_app(Scaffold(
        body: Column(children: [
          BurbujaNota(nota: n, animar: false, alEtiqueta: tocados.add),
          LineaEtiquetas(etiquetas: n.etiquetas, alTocar: tocados.add),
        ]),
      )));
      expect(find.text('con @beto +1'), findsOneWidget);
      await t.tap(find.text('con @beto +1'));
      await t.tap(find.text('@caro'));
      expect(tocados, ['beto', 'caro']);
      expect(t.takeException(), isNull);
    });
  });
}
