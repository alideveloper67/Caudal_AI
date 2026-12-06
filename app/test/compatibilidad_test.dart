// Compatibilidad musical con un amigo y «Escuchando ahora» en el perfil (nucleo/compatibilidad.dart +
// ui/compatibilidad_ui.dart): lo que contesta supabase/compatibilidad.sql limpio, las razones sin jerga,
// la huella (energía y géneros) igual que en la PC, que se sube como mucho cada 12 horas, y las tarjetas.
import 'package:caudal/nucleo/compatibilidad.dart';
import 'package:caudal/nucleo/escuchando_ahora.dart';
import 'package:caudal/nucleo/nube.dart';
import 'package:caudal/ui/compatibilidad_ui.dart';
import 'package:caudal/ui/paginas/chat_musical_ui.dart' show EscuchandoAmigos;
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _respuesta = {
  'permitido': true, 'motivo': null, 'porcentaje': 72, 'nivel': 'muy', //
  'partes': [
    {'clave': 'artistas', 'valor': 80}, {'clave': 'canciones', 'valor': 60}, //
    {'clave': 'generos', 'valor': 67}, {'clave': 'energia', 'valor': 90},
  ],
  'artistas_comunes': ['Karol G', 'Bad Bunny', 'Feid', 'Rauw'],
  'generos_comunes': ['Urbano', 'Pop'], 'canciones_comunes': 3,
  'canciones': [{'video_id': 'abc12345678', 'titulo': 'Tema'}],
  'energia': {'mia': 70, 'suya': 55},
};

class _Nube extends Sesion {
  _Nube(this.respuestas) : super('u1', 'a', 'r', DateTime.now().add(const Duration(hours: 1)));
  final Map<String, Object?> respuestas;
  final llamadas = <(String, Map<String, dynamic>)>[];

  @override
  Future<dynamic> rpc(String nombre, [Map<String, dynamic> parametros = const {}]) async {
    llamadas.add((nombre, parametros));
    final r = respuestas[nombre];
    if (r is Exception) throw r;
    return r;
  }
}

Widget _app(Widget hijo) => MaterialApp(theme: temaCaudal(), home: Scaffold(body: SingleChildScrollView(child: hijo)));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('lo que contesta la base se limpia', () {
    final c = Compatibilidad.desde(_respuesta);
    expect(c.permitido, isTrue);
    expect(c.porcentaje, 72);
    expect(c.partes.map((p) => (p.clave, p.valor)), [('artistas', 80), ('canciones', 60), ('generos', 67), ('energia', 90)]);
    expect(c.partes.map((p) => p.nombre), ['Artistas', 'Canciones', 'Géneros', 'Energía']);
    expect((c.energiaMia, c.energiaSuya), (70, 55));
    final raro = Compatibilidad.desde({
      'permitido': 'si', 'porcentaje': 140, 'partes': [{'clave': 'x', 'valor': -5}, 3], //
      'artistas_comunes': ['a', ' ', 'b', 'c', 'd', 'e', 'f'], 'energia': 4,
    });
    expect(raro.permitido, isFalse);
    expect(raro.porcentaje, 100);
    expect(raro.partes.single.valor, 0);
    expect(raro.artistasComunes, ['a', 'b', 'c', 'd', 'e']);
    expect(raro.energiaMia, isNull);
    expect(Compatibilidad.desde(null).motivo, 'no_disponible');
    expect(Compatibilidad.desde({'permitido': true, 'porcentaje': null}).porcentaje, isNull);
  });

  test('razones y frases sin jerga (las mismas que en la PC)', () {
    final c = Compatibilidad.desde(_respuesta);
    expect(c.razones('Bea'), [
      'Escuchan a los mismos artistas: Karol G, Bad Bunny, Feid.',
      'Tienen 3 canciones en común.',
      'Les gusta lo mismo: Urbano, Pop.',
      'Tu música es más movida que la de Bea.',
    ]);
    expect(c.frase('Bea'), 'Muy compatibles: tienen mucho en común.');
    final nada = Compatibilidad.desde({
      'permitido': true,
      'partes': [{'clave': 'canciones', 'valor': 0}, {'clave': 'generos', 'valor': 0}],
      'canciones_comunes': 1,
    });
    expect(nada.razones('Bea'), ['Tienen una canción en común.', 'Les gustan géneros distintos.']);
    expect(nada.frase('Bea'), contains('no hay suficiente'));
    expect(const Compatibilidad(permitido: true, nivel: 'opuestos').frase('Bea'), contains('Polos opuestos: Bea'));
    expect(const Compatibilidad(permitido: false, motivo: 'solo_amigos').explicacionMotivo('Bea'),
        contains('solo se ve entre amigos'));
    expect(const Compatibilidad(permitido: false, motivo: 'ocultas').explicacionMotivo('Bea'),
        contains('prefiere no mostrar'));
  });

  test('la huella usa lo medido y no inventa', () {
    final rasgos = <Map<String, dynamic>>[
      {'energia': 0.8, 'reproducciones': 9, 'me_gusta': true, 'genero': 'Urbano'}, // peso 12
      {'energia': 0.2, 'reproducciones': 0, 'genero': 'Urbano'}, // peso 1
      {'energia': 0.5, 'reproducciones': 2, 'genero': 'Rock'}, // peso 3
      {'energia': null, 'reproducciones': 50, 'genero': 'Rock'}, // peso 51, sin energía
      {'energia': 7, 'genero': 'Pop'}, // energía rara: fuera
      {'genero': 'Salsa'}, // una sola canción: fuera
    ];
    final h = huellaDeRasgos(rasgos);
    expect(h['energia'], ((0.8 * 12 + 0.2 + 0.5 * 3) / 16 * 100).round()); // 71, igual que en la PC
    expect(h['generos'], ['Rock', 'Urbano']);
    expect(huellaDeRasgos(rasgos.take(2)), {'energia': null, 'generos': ['Urbano']});
    expect(huellaDeRasgos(const []), {'energia': null, 'generos': <String>[]});
    final muchos = [for (final g in 'ABCDEFG'.split('')) for (var i = 0; i < 2; i++) <String, dynamic>{'genero': g}];
    expect((huellaDeRasgos(muchos)['generos'] as List).length, 5);
  });

  test('las llamadas a la nube', () async {
    final n = _Nube({'compatibilidad_con': _respuesta, 'poner_huella_musical': true});
    final c = await ApiCompatibilidad(n).con('bea-id');
    expect(c.porcentaje, 72);
    expect(n.llamadas.first.$1, 'compatibilidad_con');
    expect(n.llamadas.first.$2, {'p_otro': 'bea-id'});
    expect(await ApiCompatibilidad(n).ponerHuella({'energia': 50, 'generos': ['Pop']}), isTrue);
    expect(n.llamadas.last.$2, {'p_energia': 50, 'p_generos': ['Pop']});
    expect(await HuellaMusical.actualizar(null, null), isFalse);
  });

  testWidgets('la tarjeta enseña el porcentaje, las partes y por qué', (t) async {
    final sem = t.ensureSemantics();
    await t.pumpWidget(_app(TarjetaCompatibilidad(
        otro: 'bea-id', nombre: 'Bea', cargar: () async => Compatibilidad.desde(_respuesta))));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.text('72%'), findsOneWidget);
    expect(find.text('Compatibilidad musical'), findsOneWidget);
    expect(find.text('Muy compatibles: tienen mucho en común.'), findsOneWidget);
    expect(find.text('Energía'), findsOneWidget);
    expect(find.text('Tienen 3 canciones en común.'), findsOneWidget);
    expect(find.text('Ver nuestra lista mezclada'), findsOneWidget);
    expect(find.bySemanticsLabel('Artistas: 80 por ciento'), findsOneWidget);
    sem.dispose();
  });

  testWidgets('sin poder comparar: respaldo, aviso o nada', (t) async {
    await t.pumpWidget(_app(TarjetaCompatibilidad(
        otro: 'x', nombre: 'Bea', respaldo: const Text('Afinidad de siempre'),
        cargar: () async => Compatibilidad.desde({'permitido': false, 'motivo': 'solo_amigos'}))));
    await t.pump();
    expect(find.text('Afinidad de siempre'), findsOneWidget);
    await t.pumpWidget(_app(TarjetaCompatibilidad(
        key: const ValueKey(2), otro: 'x', nombre: 'Bea', respaldo: const Text('Afinidad de siempre'),
        cargar: () async => throw const SinConexion())));
    await t.pump();
    expect(find.text('Afinidad de siempre'), findsOneWidget); // base vieja o sin red
    await t.pumpWidget(_app(TarjetaCompatibilidad(
        key: const ValueKey(3), otro: 'x', nombre: 'Bea',
        cargar: () async => Compatibilidad.desde({'permitido': false, 'motivo': 'ocultas'}))));
    await t.pump();
    expect(find.textContaining('prefiere no mostrar'), findsOneWidget);
    await t.pumpWidget(_app(TarjetaCompatibilidad(
        key: const ValueKey(4), otro: 'x', nombre: 'Bea', conLista: false,
        cargar: () async => Compatibilidad.desde({'permitido': true, 'porcentaje': null}))));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.text('—'), findsOneWidget);
    expect(find.textContaining('escuchen un poco más'), findsOneWidget);
    expect(find.text('Ver nuestra lista mezclada'), findsNothing);
  });

  testWidgets('«Escuchando ahora» en el perfil aparece, cambia y se va', (t) async {
    final f = EscuchandoAmigos.i;
    addTearDown(() => f.value = const {});
    await t.pumpWidget(_app(EscuchandoEnPerfil(otro: 'bea-id', nombre: 'Bea', fuente: f)));
    expect(find.text('Escuchando ahora'), findsNothing);
    Escuchando e({String? sala}) => Escuchando(
        id: 'bea-id', usuario: 'bea', nombre: 'Bea', sala: sala, actualizado: DateTime.now(),
        pista: const {'video_id': 'abc12345678', 'titulo': 'Provenza', 'artista': 'Karol G', 'miniatura': ''});
    f.value = {'bea-id': e()};
    await t.pump();
    expect(find.text('Escuchando ahora'), findsOneWidget);
    expect(find.text('Provenza'), findsOneWidget);
    expect(find.text('Escuchar juntos'), findsOneWidget);
    f.value = {'bea-id': e(sala: 'ABC123')};
    await t.pump();
    expect(find.text('Unirme'), findsOneWidget);
    expect(find.text('Escuchando ahora en una sala'), findsOneWidget);
    // lo de hace más de 10 minutos ya no se enseña
    f.value = {
      'bea-id': Escuchando(id: 'bea-id', usuario: 'bea', nombre: 'Bea', pista: const {'titulo': 'Vieja'},
          actualizado: DateTime.now().subtract(const Duration(minutes: 11)))
    };
    await t.pump();
    expect(find.text('Escuchando ahora'), findsNothing);
    await t.pumpWidget(const SizedBox()); // las barritas animadas se van con el árbol
  });
}
