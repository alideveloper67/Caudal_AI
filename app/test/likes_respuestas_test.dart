import 'package:caudal/nucleo/historias.dart';
import 'package:caudal/nucleo/insignia_mensajes.dart';
import 'package:caudal/nucleo/nube.dart';
import 'package:caudal/nucleo/perfil_social.dart';
import 'package:caudal/ui/paginas/historias_ui.dart' show RespuestaHistoriaEnChat;
import 'package:caudal/ui/paginas/perfil_social_ui.dart' show BotonMeGusta;
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _cancion = {'video_id': 'abc123', 'titulo': 'Canción', 'artista': 'Artista', 'miniatura': ''};

Map<String, dynamic> _nota({String? reaccion, int total = 0}) => {
      'id': 7,
      'cancion': _cancion,
      'texto': 'Hoy suena esto',
      'vence': DateTime.now().add(const Duration(hours: 5)).toUtc().toIso8601String(),
      'es_mia': false,
      'mi_reaccion': reaccion,
      'total_reacciones': total,
    };

const _falta = ErrorNube('El servidor de cuentas respondió un error (404).');

void main() {
  group('insignia de mensajes (misma regla que el escritorio)', () {
    test('0 o menos no se enseña; 1..99 el número; 100 o más «+99»', () {
      expect(textoInsignia(0), isNull);
      expect(textoInsignia(-3), isNull);
      expect(textoInsignia(1), '1');
      expect(textoInsignia(42), '42');
      expect(textoInsignia(99), '99');
      expect(textoInsignia(100), '+99');
      expect(textoInsignia(5000), '+99');
    });

    test('la descripción para el lector de pantalla y la suma de chats y grupos', () {
      expect(descripcionInsignia(0), 'Mensajes');
      expect(descripcionInsignia(3), 'Mensajes, 3 sin leer');
      expect(descripcionInsignia(120), 'Mensajes, más de 99 sin leer');
      expect(totalSinLeer(3, 4), 7);
      expect(totalSinLeer(null, 4), 4);
      expect(totalSinLeer(2, null), 2);
      expect(totalSinLeer(-1, null), 0);
    });
  });

  group('me gusta a una nota', () {
    late List<(String, Map<String, dynamic>)> llamadas;
    late Map<String, Object> fallos;
    PerfilSocialApi api() => PerfilSocialApi((n, p) async {
          llamadas.add((n, p));
          final f = fallos[n];
          if (f != null) throw f;
          return n == 'reaccionar_nota'
              ? _nota(reaccion: (p['p_emoji'] as String).isEmpty ? null : p['p_emoji'] as String, total: 1)
              : _nota(reaccion: p['p_si'] == true ? '💖' : null, total: p['p_si'] == true ? 1 : 0);
        });
    setUp(() {
      llamadas = [];
      fallos = {};
    });

    test('usa me_gusta_nota', () async {
      final n = await api().meGustaNota(7, true);
      expect(llamadas.single.$1, 'me_gusta_nota');
      expect(llamadas.single.$2, {'p_nota': 7, 'p_si': true});
      expect(n!.meGusta, isTrue);
      expect(n.totalMeGusta, 1);
    });

    test('sin el SQL nuevo usa la reacción de siempre con 💖 (y quitar = vacío)', () async {
      fallos['me_gusta_nota'] = _falta;
      final n = await api().meGustaNota(7, true);
      expect(llamadas.map((l) => l.$1), ['me_gusta_nota', 'reaccionar_nota']);
      expect(llamadas.last.$2, {'p_nota': 7, 'p_emoji': '💖'});
      expect(n!.meGusta, isTrue);
      await api().meGustaNota(7, false);
      expect(llamadas.last.$2, {'p_nota': 7, 'p_emoji': ''});
    });

    test('otro error no cae a la reacción vieja: se lanza (la pantalla lo deja como estaba)', () async {
      fallos['me_gusta_nota'] = const ErrorNube('Esa nota ya no está.');
      await expectLater(api().meGustaNota(7, true), throwsA(isA<ErrorNube>()));
      expect(llamadas.map((l) => l.$1), ['me_gusta_nota']);
      fallos['me_gusta_nota'] = const SinConexion();
      await expectLater(api().meGustaNota(7, true), throwsA(isA<SinConexion>()));
    });

    test('una reacción vieja con emoji cuenta como me gusta; conMeGusta suma y resta', () {
      final vieja = NotaMusical.desde(_nota(reaccion: '🔥', total: 3))!;
      expect(vieja.meGusta, isTrue);
      expect(vieja.conMeGusta(true), same(vieja));
      final sin = vieja.conMeGusta(false);
      expect(sin.meGusta, isFalse);
      expect(sin.totalMeGusta, 2);
      expect(sin.conMeGusta(true).miReaccion, '💖');
      expect(sin.conMeGusta(true).totalMeGusta, 3);
    });

    test('responder_nota manda el texto limpio y devuelve el chat', () async {
      final a = PerfilSocialApi((n, p) async {
        llamadas.add((n, p));
        return {'chat': 'c9', 'mensaje': 3};
      });
      expect(await a.responderNota(7, '  hola\r\n\n\n\nqué tal  '), 'c9');
      expect(llamadas.single.$1, 'responder_nota');
      expect(llamadas.single.$2, {'p_nota': 7, 'p_texto': 'hola\n\nqué tal'});
      expect(RespuestaNota.limpiar('x' * 400).length, 300);
    });

    test('faltaEnServidor solo reconoce la función que falta', () {
      expect(faltaEnServidor(_falta), isTrue);
      expect(faltaEnServidor(const ErrorNube('Esa nota ya no está.')), isFalse);
      expect(faltaEnServidor(const SinConexion()), isFalse);
      expect(faltaEnServidor(Exception('x')), isFalse);
    });
  });

  group('respuesta a una nota en el chat', () {
    test('la tarjeta lleva la nota citada y se limpia para sonar', () {
      final n = NotaMusical.desde(_nota())!;
      final t = RespuestaNota.tarjeta(n);
      expect(RespuestaNota.es(t), isTrue);
      expect(RespuestaNota.texto(t), 'Hoy suena esto');
      expect(t['video_id'], 'abc123');
      expect(RespuestaNota.pistaLimpia(t).containsKey('nota'), isFalse);
      expect(RespuestaNota.es({'titulo': 'x'}), isFalse);
      expect(RespuestaHistoria.es(t), isFalse, reason: 'no se confunde con la de una historia');
    });

    testWidgets('«Respondió a tu nota» con la cita', (t) async {
      final p = RespuestaNota.tarjeta(NotaMusical.desde(_nota())!);
      await t.pumpWidget(MaterialApp(
          theme: temaCaudal(),
          home: Scaffold(
              body: Column(children: [
            RespuestaHistoriaEnChat(pista: p, mio: false, deNota: true),
            RespuestaHistoriaEnChat(pista: p, mio: true, deNota: true),
          ]))));
      expect(find.text('Respondió a tu nota'), findsOneWidget);
      expect(find.text('Respondiste a su nota'), findsOneWidget);
      expect(find.text('«Hoy suena esto»'), findsNWidgets(2));
      expect(t.takeException(), isNull);
    });
  });

  group('me gusta a una historia', () {
    test('el modelo: el dueño ve el total y quién; los demás no', () {
      final mia = MeGustaHistoria.desde({
        'id': 1, 'es_mia': true, 'me_gusta': false, 'total': 2,
        'personas': [
          {'usuario': 'beto', 'nombre': 'Beto', 'creado': '2026-12-09T10:00:00Z'},
          {'nombre': 'sin usuario'},
        ],
      })!;
      expect(mia.total, 2);
      expect(mia.personas.length, 1);
      expect(mia.resumen, 'Le gustó a 2 personas');
      final otra = MeGustaHistoria.desde({'id': 1, 'es_mia': false, 'me_gusta': true})!;
      expect(otra.total, isNull);
      expect(otra.meGusta, isTrue);
      expect(otra.con(false).meGusta, isFalse);
      expect(MeGustaHistoria.desde('raro'), isNull);
      expect(const MeGustaHistoria(total: 1).resumen, 'Le gustó a 1 persona');
      expect(const MeGustaHistoria(total: 0).resumen, 'A nadie le gustó todavía');
    });

    test('la API: likes nunca lanza; meGusta manda p_si', () async {
      final llamadas = <(String, Map<String, dynamic>)>[];
      final api = HistoriasApi((n, p) async {
        llamadas.add((n, p));
        if (n == 'likes_historia') throw _falta;
        return {'id': 4, 'me_gusta': p['p_si']};
      });
      expect(await api.likes(4), isNull);
      expect((await api.meGusta(4, true))!.meGusta, isTrue);
      expect(llamadas.last.$1, 'me_gusta_historia');
      expect(llamadas.last.$2, {'p_id': 4, 'p_si': true});
    });
  });

  testWidgets('el corazón cambia de forma y de texto', (t) async {
    var pulsado = 0;
    Widget boton(bool activo) => MaterialApp(
        home: Scaffold(body: BotonMeGusta(activo: activo, alPulsar: () => pulsado++)));
    await t.pumpWidget(boton(false));
    expect(find.byIcon(Icons.favorite_border_rounded), findsOneWidget);
    await t.tap(find.byTooltip('Me gusta'));
    expect(pulsado, 1);
    await t.pumpWidget(boton(true));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);
    expect(find.byTooltip('Quitar me gusta'), findsOneWidget);
  });
}
