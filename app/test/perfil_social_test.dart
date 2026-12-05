import 'package:caudal/nucleo/nube.dart';
import 'package:caudal/nucleo/perfil_social.dart';
import 'package:caudal/nucleo/social.dart';
import 'package:caudal/ui/paginas/compartir_perfil.dart';
import 'package:caudal/ui/paginas/notas_fila.dart';
import 'package:caudal/ui/paginas/perfil_mural.dart';
import 'package:caudal/ui/paginas/perfil_social_ui.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _cancion = {'video_id': 'abc123', 'titulo': 'Canción', 'artista': 'Artista', 'miniatura': ''};

Map<String, dynamic> _nota({bool mia = false, String texto = 'Hoy suena esto', List reacciones = const []}) => {
      'id': 7,
      'cancion': _cancion,
      'texto': texto,
      'creado': DateTime.now().toUtc().toIso8601String(),
      'vence': DateTime.now().add(const Duration(hours: 5, minutes: 10)).toUtc().toIso8601String(),
      'es_mia': mia,
      'mi_reaccion': mia ? null : '🔥',
      'total_reacciones': 3,
      'reacciones': reacciones,
      'usuario': 'ana',
      'nombre': 'Ana',
      'foto_url': '',
      'user_id': 'u1',
      'marco': 'oro',
    };

Map<String, dynamic> _social({bool propio = true}) => {
      'es_mio': propio,
      'nota': _nota(mia: propio),
      'presentacion': {..._cancion, 'inicio': 45},
      'racha': {'actual': 12, 'record': 30},
      'animo': {'emoji': '😎', 'color': '#22d3ee'},
      'vitrina': [
        {'tipo': 'lista', 'id': 'l1', 'nombre': 'Mi lista', 'total': 12, 'miniatura': '', 'publica': true},
        {'tipo': 'cancion', ..._cancion},
        {'tipo': 'rara'},
      ],
      'mural_abierto': true,
      'puedo_escribir_mural': !propio,
      'cumple_hoy': false,
      'completo': false,
      'aro': false,
      if (propio) 'pasos': {'foto': true, 'descripcion': true, 'nota': true, 'vitrina': false, 'presentacion': false, 'animo': false},
      if (propio) 'ocultar_visitas': false,
    };

Widget _app(Widget hijo, {Size? tam, bool sinAnimar = true}) => MaterialApp(
      theme: temaCaudal().copyWith(splashFactory: InkRipple.splashFactory),
      home: MediaQuery(
        data: MediaQueryData(size: tam ?? const Size(412, 915), disableAnimations: sinAnimar),
        child: Scaffold(body: SingleChildScrollView(child: hijo)),
      ),
    );

void main() {
  // ============================================================ modelos
  group('Modelos del perfil social', () {
    test('PerfilSocial lee todo y tolera lo raro', () {
      final ps = PerfilSocial.desde(_social())!;
      expect(ps.esMio, isTrue);
      expect(ps.nota!.texto, 'Hoy suena esto');
      expect(ps.nota!.autor!.marco, 'oro');
      expect(ps.presentacion!.inicio, 45);
      expect(ps.racha!.actual, 12);
      expect(ps.racha!.texto, '12 días seguidos');
      expect(ps.animo!.color, '#22D3EE', reason: 'el color se normaliza a mayúsculas');
      expect(ps.animo!.nombre, 'Relajado');
      expect(ps.vitrina.length, 2, reason: 'lo que no es lista ni canción se ignora');
      expect(ps.vitrina.first.esLista, isTrue);
      expect(ps.vitrina.first.detalle, '12 canciones');
      expect(ps.vitrina.last.cancion!.videoId, 'abc123');
      expect(ps.pasos!.porcentaje, 50);
      expect(ps.pasos!.siguiente, 'vitrina');
      expect(PerfilSocial.desde(null), isNull);
      expect(PerfilSocial.desde('basura'), isNull);
      final vacio = PerfilSocial.desde(<String, dynamic>{})!;
      expect(vacio.nota, isNull);
      expect(vacio.muralAbierto, isTrue, reason: 'sin dato, el mural está abierto');
      expect(vacio.usarAroCompleto, isTrue);
    });

    test('una nota sin canción o sin id no existe', () {
      expect(NotaMusical.desde({'id': 1, 'cancion': {'titulo': 'x'}}), isNull);
      expect(NotaMusical.desde({'id': 0, 'cancion': _cancion}), isNull);
      final n = NotaMusical.desde(_nota(mia: true, reacciones: [
        {'usuario': 'beto', 'nombre': 'Beto', 'foto_url': '', 'emoji': '🎶'},
        {'nombre': 'sin usuario'},
      ]))!;
      expect(n.reacciones.length, 1);
      expect(n.reacciones.first.emoji, '🎶');
      expect(n.horasRestantes(), 6);
      expect(n.conReaccion('💖', 4).miReaccion, '💖');
    });

    test('ánimo: solo emojis y colores de la paleta', () {
      expect(Animo.desde({'emoji': '💩', 'color': '#FF5C8A'}), isNull);
      expect(Animo.desde({'emoji': '😊', 'color': '#123456'})!.color, PaletaPerfil.coloresAnimo.first.$2);
      // misma lista que el servidor
      expect(PaletaPerfil.emojisAnimo.length, 16);
      expect(PaletaPerfil.emojisNota.length, 8);
      for (final e in [...PaletaPerfil.emojisAnimo, ...PaletaPerfil.emojisNota]) {
        expect(e.runes.length, 1, reason: '$e debe ser un solo punto de código');
      }
    });

    test('racha y presentación se mantienen en sus límites', () {
      expect(Racha.desde({'actual': -3, 'record': 2})!.actual, 0);
      expect(Racha.desde({'actual': 5, 'record': 2})!.record, 5, reason: 'el récord nunca es menor que la racha');
      expect(Racha.desde({'actual': 1})!.texto, '1 día seguido');
      expect(Presentacion.desde({..._cancion, 'inicio': 9999})!.inicio, 600);
      expect(Presentacion.desde({'titulo': 'sin id'}), isNull);
      expect(Presentacion(cancion: CancionFav.desde(_cancion)!, inicio: 30).aJson()['inicio'], 30);
    });

    test('vitrina: lo que se manda al servidor', () {
      final c = PiezaVitrina.cancion(CancionFav.desde(_cancion)!);
      expect(c.aJson(), {'tipo': 'cancion', ..._cancion});
      expect(const PiezaVitrina.lista(listaId: 'x').aJson(), {'tipo': 'lista', 'id': 'x'});
      expect(const PiezaVitrina.lista(listaId: 'x', total: 1).detalle, '1 canción');
    });

    test('pasos del perfil completo', () {
      final p = PasosPerfil.desde({for (final k in PasosPerfil.orden) k: true})!;
      expect(p.completo, isTrue);
      expect(p.porcentaje, 100);
      expect(p.siguiente, isNull);
      expect(p.con('foto', false).porcentaje, 83);
      expect(PasosPerfil.desde({})!.porcentaje, 0);
    });

    test('mural', () {
      final m = Mural.desde({
        'abierto': true,
        'puedo_escribir': true,
        'cumple_hoy': true,
        'entradas': [
          {'id': 1, 'cancion': _cancion, 'mensaje': 'Para ti', 'de_cumple': true, 'autor': {'usuario': 'beto'}, 'puedo_borrar': true},
          {'id': 2, 'cancion': _cancion, 'autor': {'nombre': 'sin usuario'}},
          {'id': 3, 'cancion': {'titulo': 'x'}, 'autor': {'usuario': 'eva'}},
        ],
      })!;
      expect(m.entradas.length, 1);
      expect(m.entradas.first.deCumple, isTrue);
      expect(m.sin(1).entradas, isEmpty);
      expect(m.sin(1).cumpleHoy, isTrue);
    });
  });

  group('Aviso de la semana', () {
    test('la frase cuenta lo que pasó, en buen español', () {
      expect(const ActividadPerfil().frase, '');
      expect(const ActividadPerfil(visitas: 3, reacciones: 2).frase, 'Esta semana 3 personas vieron tu perfil y a 2 les gustó tu nota.');
      expect(const ActividadPerfil(visitas: 1).frase, 'Esta semana 1 persona vio tu perfil.');
      expect(const ActividadPerfil(visitas: 2, escuchas: 1, reacciones: 1).frase,
          'Esta semana 2 personas vieron tu perfil, 1 persona escuchó tu música y a 1 le gustó tu nota.');
      expect(const ActividadPerfil(escuchas: 4).frase, 'Esta semana 4 personas escucharon tu música.');
    });

    test('lo que hizo cada amigo', () {
      final a = ActividadPerfil.desde({
        'visitas': 2,
        'personas': [
          {'usuario': 'beto', 'tipos': ['visita', 'play_nota', 'reaccion_nota'], 'ultimo': '2026-12-01T10:00:00Z'},
          {'usuario': 'eva', 'tipos': ['play_presentacion']},
        ],
      })!;
      expect(a.personas.first.resumen, 'vio tu perfil, escuchó tu música y reaccionó a tu nota');
      expect(a.personas.last.resumen, 'escuchó tu música');
      expect(a.hayAlgo, isTrue);
    });

    test('la semana se cuenta de lunes a domingo (ISO)', () {
      expect(PreferenciasPerfilSocial.claveSemana(DateTime(2026, 12, 5)), '2026-W49');
      expect(PreferenciasPerfilSocial.claveSemana(DateTime(2026, 11, 30)), '2026-W49', reason: 'lunes');
      expect(PreferenciasPerfilSocial.claveSemana(DateTime(2026, 12, 6, 23, 59)), '2026-W49', reason: 'domingo');
      expect(PreferenciasPerfilSocial.claveSemana(DateTime(2026, 12, 7)), '2026-W50');
      expect(PreferenciasPerfilSocial.claveSemana(DateTime(2027, 1, 1)), '2026-W53');
      expect(PreferenciasPerfilSocial.claveSemana(DateTime(2027, 1, 4)), '2027-W01');
    });

    test('sale una vez por semana y por cuenta', () async {
      SharedPreferences.setMockInitialValues({});
      final p = await SharedPreferences.getInstance();
      final sabado = DateTime(2026, 12, 5);
      expect(await PreferenciasPerfilSocial.tocaResumen('a', sabado, p), isTrue);
      expect(await PreferenciasPerfilSocial.tocaResumen('a', sabado.add(const Duration(days: 1)), p), isFalse);
      expect(await PreferenciasPerfilSocial.tocaResumen('b', sabado, p), isTrue, reason: 'otra cuenta');
      expect(await PreferenciasPerfilSocial.tocaResumen('a', sabado.add(const Duration(days: 2)), p), isTrue, reason: 'semana nueva');
    });

    test('las presentaciones suenan solas salvo que se apague', () async {
      SharedPreferences.setMockInitialValues({});
      expect(await PreferenciasPerfilSocial.presentacionesSuenan(), isTrue);
      await PreferenciasPerfilSocial.ponerPresentacionesSuenan(false);
      expect(await PreferenciasPerfilSocial.presentacionesSuenan(), isFalse);
    });

    test('haceCuanto', () {
      final ahora = DateTime(2026, 12, 5, 12);
      expect(haceCuanto(ahora.subtract(const Duration(seconds: 20)), ahora), 'hace un momento');
      expect(haceCuanto(ahora.subtract(const Duration(minutes: 5)), ahora), 'hace 5 min');
      expect(haceCuanto(ahora.subtract(const Duration(hours: 3)), ahora), 'hace 3 h');
      expect(haceCuanto(ahora.subtract(const Duration(days: 1, hours: 2)), ahora), 'hace 1 día');
      expect(haceCuanto(null), '');
    });
  });

  // ============================================================ la API (con un servidor falso)
  group('PerfilSocialApi', () {
    late List<(String, Map<String, dynamic>)> llamadas;
    late Object? Function(String) respuesta;
    PerfilSocialApi api() => PerfilSocialApi((n, p) async {
          llamadas.add((n, p));
          final r = respuesta(n);
          if (r is Exception) throw r;
          return r;
        });
    setUp(() {
      llamadas = [];
      respuesta = (_) => null;
    });

    test('las lecturas no rompen si el servidor aún no tiene la función', () async {
      respuesta = (_) => const ErrorNube('Could not find the function');
      expect(await api().de('Ana'), isNull);
      expect(await api().notasAmigos(), isEmpty);
      expect(await api().mural('ana'), isNull);
      expect(await api().actividad(), isNull);
      expect(llamadas.first.$2['p_usuario'], 'ana', reason: 'el usuario va en minúsculas');
    });

    test('sin conexión, las lecturas avisan', () async {
      respuesta = (_) => const SinConexion();
      expect(() => api().de('ana'), throwsA(isA<SinConexion>()));
    });

    test('visitas y escuchas nunca lanzan', () async {
      respuesta = (_) => const SinConexion();
      await api().registrarVisita('@Ana');
      await api().registrarEscucha('ana', 'nota');
      expect(llamadas.map((l) => l.$1), ['registrar_visita_perfil', 'registrar_escucha_perfil']);
      expect(llamadas.first.$2['p_usuario'], 'ana');
    });

    test('publicar una nota manda la canción y el texto limpio y corto', () async {
      respuesta = (_) => _nota(mia: true);
      final n = await api().publicarNota(CancionFav.desde(_cancion)!, '  hola\n  mundo ${'x' * 100}');
      expect(n, isNotNull);
      final p = llamadas.single.$2;
      expect(p['p_cancion'], _cancion);
      expect((p['p_texto'] as String).length, 60);
      expect((p['p_texto'] as String).startsWith('hola mundo'), isTrue);
    });

    test('guardar solo manda lo que cambia', () async {
      respuesta = (_) => _social();
      await api().guardarAnimo(const Animo(emoji: '😊', color: '#FF5C8A'));
      await api().guardarAnimo(null);
      await api().guardarVitrina([
        for (var i = 0; i < 5; i++) PiezaVitrina.lista(listaId: 'l$i'),
      ]);
      await api().guardarPresentacion(null);
      expect(llamadas[0].$2['p_cambios'], {'animo_emoji': '😊', 'animo_color': '#FF5C8A'});
      expect(llamadas[1].$2['p_cambios'], {'animo_emoji': null, 'animo_color': null});
      expect((llamadas[2].$2['p_cambios']['vitrina'] as List).length, 3, reason: 'como mucho 3');
      expect(llamadas[3].$2['p_cambios'], {'presentacion': null});
    });

    test('reaccionar con emoji vacío quita la reacción; dejar en el mural recorta el mensaje', () async {
      respuesta = (_) => _nota();
      await api().reaccionar(7, null);
      expect(llamadas.single.$2, {'p_nota': 7, 'p_emoji': ''});
      respuesta = (_) => {'id': 1};
      await api().dejarEnMural('Ana', CancionFav.desde(_cancion)!, 'línea\nlínea ${'y' * 200}');
      final m = llamadas.last.$2['p_mensaje'] as String;
      expect(m.length, 140);
      expect(m.contains('\n'), isFalse);
    });
  });

  // ============================================================ pantallas
  group('Piezas del perfil', () {
    testWidgets('la burbuja de la nota y la invitación', (t) async {
      final n = NotaMusical.desde(_nota())!;
      var toques = 0;
      await t.pumpWidget(_app(Column(children: [
        BurbujaNota(nota: n, alPulsar: () => toques++),
        const BurbujaNota(invitar: true),
        const BurbujaNota(), // sin nota ni invitación: nada
      ])));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text('Hoy suena esto'), findsOneWidget);
      expect(find.text('Tu nota'), findsOneWidget);
      await t.tap(find.text('Hoy suena esto'));
      expect(toques, 1);
      expect(t.takeException(), isNull);
    });

    testWidgets('racha, ánimo y aro se dibujan (también animados)', (t) async {
      await t.pumpWidget(_app(
        const Column(children: [
          LlamaRacha(racha: Racha(actual: 12, record: 30)),
          LlamaRacha(racha: Racha()),
          ChipAnimo(animo: Animo(emoji: '🥳', color: '#A78BFA')),
          ChipAnimo(propio: true),
          ChipAnimo(), // ajeno sin ánimo: nada
          AroCaudal(radio: 40, child: SizedBox(width: 80, height: 80)),
          SizedBox(height: 200, width: 400, child: FiestaCumple()),
        ]),
        sinAnimar: false,
      ));
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(milliseconds: 300));
      }
      expect(find.text('12'), findsOneWidget);
      expect(find.text('De fiesta'), findsOneWidget);
      expect(find.text('Tu ánimo'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('«Tu perfil al 50 %» lleva a cada paso pendiente', (t) async {
      final pasados = <String>[];
      final pasos = PasosPerfil.desde(_social()['pasos'])!;
      await t.pumpWidget(_app(ProgresoPerfil(pasos: pasos, completo: false, alPaso: pasados.add)));
      await t.pump(const Duration(seconds: 1));
      expect(find.text('Tu perfil al 50 %'), findsOneWidget);
      await t.tap(find.text('Tu vitrina'));
      await t.tap(find.text('Foto de perfil')); // ya está hecho: no hace nada
      expect(pasados, ['vitrina']);
      await t.pumpWidget(_app(ProgresoPerfil(pasos: pasos, completo: true, alPaso: pasados.add, alCambiarAro: (_) {})));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text('Perfil completo'), findsOneWidget);
      expect(find.byType(Switch), findsOneWidget);
    });

    testWidgets('vitrina, visitas, mural y aviso sin desbordes en un teléfono chico', (t) async {
      t.view.physicalSize = const Size(320, 568) * 2;
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      final ps = PerfilSocial.desde(_social())!;
      final actividad = ActividadPerfil.desde({
        'visitas': 3, 'escuchas': 1, 'reacciones': 2,
        'personas': [for (var i = 0; i < 6; i++) {'usuario': 'u$i', 'nombre': 'Persona $i', 'tipos': ['visita']}],
      })!;
      final entrada = Mural.desde({
        'entradas': [
          {'id': 1, 'cancion': _cancion, 'mensaje': 'Un mensaje bastante largo para ver que el papelito no se desborda nunca jamás',
            'de_cumple': true, 'autor': {'usuario': 'beto', 'nombre': 'Beto con un nombre larguísimo de verdad'}, 'puedo_borrar': true},
        ],
      })!.entradas.first;
      await t.pumpWidget(MaterialApp(
        theme: temaCaudal(),
        home: Scaffold(
          body: SingleChildScrollView(child: Column(children: [
            VitrinaMusical(piezas: ps.vitrina, color: Colors.cyan, propia: true, alEditar: () {}),
            const VitrinaMusical(piezas: [], color: Colors.cyan, propia: true),
            const VitrinaMusical(piezas: [], color: Colors.cyan), // ajena y vacía: nada
            TarjetaVisitas(actividad: actividad, color: Colors.cyan),
            TarjetaMural(entrada: entrada, color: Colors.pink, alBorrar: () {}, alReportar: () {}),
            AvisoSemanaPerfil(actividad: actividad, alCerrar: () {}),
            const BotonCumple(nombre: 'Alguien con un nombre largo', alPulsar: _nada),
          ])),
        ),
      ));
      await t.pump(const Duration(seconds: 1));
      expect(t.takeException(), isNull);
      expect(find.text('Mi vitrina'), findsNWidgets(2), reason: 'la llena y la vacía (propias); la ajena vacía no sale');
      expect(find.text('Presume tu música'), findsOneWidget);
      expect(find.text('Tu semana en Caudal'), findsOneWidget);
      expect(find.text('Dedícale una canción en su mural'), findsOneWidget);
      expect(find.text(actividad.frase), findsOneWidget);
    });

    testWidgets('la fila de notas: la mía primero y las de mis amigos', (t) async {
      final notas = [
        NotaMusical.desde(_nota(mia: true))!,
        NotaMusical.desde({..._nota(), 'id': 8, 'usuario': 'beto', 'nombre': 'Beto', 'texto': 'La de Beto'})!,
      ];
      await t.pumpWidget(_app(FilaNotas(notas: notas)));
      await t.pump(const Duration(milliseconds: 600));
      expect(find.text('Tu nota'), findsOneWidget);
      expect(find.text('Beto'), findsOneWidget);
      expect(find.text('La de Beto'), findsOneWidget);
      // sin notas de amigos, la fila no ocupa lugar (salvo que se pida)
      await t.pumpWidget(_app(FilaNotas(notas: [notas.first])));
      await t.pump();
      expect(find.text('Tu nota'), findsNothing);
      await t.pumpWidget(_app(const FilaNotas(notas: [], mostrarVacia: true)));
      await t.pump();
      expect(find.text('Tu nota'), findsNWidgets(2), reason: 'la invitación y el nombre');
      expect(t.takeException(), isNull);
    });

    testWidgets('la sección del mural no aparece sin API', (t) async {
      await t.pumpWidget(_app(const SeccionMural(usuario: 'ana', nombre: 'Ana', propio: false, color: Colors.cyan, api: null)));
      await t.pump();
      expect(find.text('Su mural'), findsNothing);
    });
  });

  group('Tarjeta para historias con lo social', () {
    const tamanos = <(String, Size, double)>[
      ('telefono chico', Size(320, 568), 2.0),
      ('telefono', Size(412, 915), 2.6),
      ('escritorio', Size(1440, 900), 1.0),
    ];
    final perfil = Perfil(
      id: 'x',
      usuario: 'arkhux',
      nombre: 'Una persona con un nombre bastante largo para probar',
      bio: 'Me encanta la música de todo tipo. Cumbia, rock, baladas y mucho más para el camino.',
      frase: 'La vida es una canción',
      generos: const ['Cumbia', 'Rock', 'Baladas', 'Salsa', 'Pop'],
      cancionFav: const CancionFav(titulo: 'Una canción muy muy larga de prueba', artista: 'Artista'),
      likes: 120,
      numSubidas: 4,
      numero: 7,
      topArtistas: const [ArtistaTop(nombre: 'Artista uno'), ArtistaTop(nombre: 'Dos'), ArtistaTop(nombre: 'Tres largo')],
    );
    final social = PerfilSocial.desde({..._social(), 'aro': true, 'completo': true})!;
    for (final (nombre, tam, dpr) in tamanos) {
      for (final estilo in [0, 1, 2]) {
        testWidgets('sin desbordes · $nombre · estilo $estilo', (t) async {
          t.view.physicalSize = tam * dpr;
          t.view.devicePixelRatio = dpr;
          addTearDown(t.view.reset);
          await t.pumpWidget(MaterialApp(
            theme: temaCaudal(),
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 300,
                  child: AspectRatio(aspectRatio: 9 / 16, child: TarjetaPerfilCompartible(perfil: perfil, estilo: estilo, social: social)),
                ),
              ),
            ),
          ));
          await t.pump(const Duration(milliseconds: 200));
          expect(t.takeException(), isNull);
          expect(find.text('Hoy suena esto'), findsOneWidget, reason: 'la nota sale en la tarjeta');
          expect(find.textContaining('12 días seguidos'), findsOneWidget, reason: 'y la racha');
          expect(find.textContaining('Relajado'), findsOneWidget, reason: 'y el ánimo');
          expect(find.byType(AroCaudal), findsOneWidget, reason: 'y el Aro Caudal');
        });
      }
    }
  });
}

void _nada() {}
