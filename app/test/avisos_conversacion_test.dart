// Avisos tipo WhatsApp: los campos nuevos que manda lo nativo (foto, conversación, recientes) y el enlace de
// las etiquetas. Solo lógica (sin pantallas); el aviso de arriba se prueba en aviso_arriba_test.dart.

import 'package:caudal/nucleo/notificaciones.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _chat = AvisoApp.desde({
  'tipo': 'mensaje',
  'titulo': 'Ana',
  'texto': 'hola (+1 más)',
  'enlace': 'caudal://aviso?ir=chat&chat=c1&usuario=ana',
  'nombre': 'Ana',
  'usuario': 'ana',
  'foto_url': '',
  'conv_tipo': 'chat',
  'conv_id': 'c1',
  'es_grupo': false,
  'recientes': [
    {'autor': 'Ana', 'foto_url': '', 'texto': 'hola', 'ms': 1700000000000},
    {'autor': 'Ana', 'foto_url': '', 'texto': '¿vienes?', 'ms': 1700000060000},
  ],
});

final _grupo = AvisoApp.desde({
  'tipo': 'grupo',
  'titulo': 'Rockeros',
  'texto': 'Dani: temazo',
  'enlace': 'caudal://aviso?ir=grupo&id=g1',
  'nombre': 'Rockeros',
  'conv_tipo': 'grupo',
  'conv_id': 'g1',
  'es_grupo': true,
  'recientes': [
    {'autor': 'Beto', 'foto_url': 'https://x/beto.png', 'texto': 'hola', 'ms': 1},
    {'autor': 'Dani', 'foto_url': 'https://x/dani.png', 'texto': 'temazo', 'ms': 2},
  ],
});

const _etiqueta = AvisoApp(
  tipo: 'etiqueta',
  titulo: 'Ana te etiquetó en su historia',
  texto: 'Toca para verla',
  enlace: 'caudal://aviso?ir=etiqueta&usuario=ana&tipo=historia',
  nombre: 'Ana',
  usuario: 'ana',
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('AvisoApp con los campos nuevos', () {
    test('chat: persona, conversación y recientes', () {
      expect(_chat.nombre, 'Ana');
      expect(_chat.usuario, 'ana');
      expect(_chat.convTipo, 'chat');
      expect(_chat.convId, 'c1');
      expect(_chat.esGrupo, isFalse);
      expect(_chat.recientes, hasLength(2));
      expect(_chat.ultimo!.texto, '¿vienes?');
      expect(_chat.ultimo!.ms, 1700000060000);
      expect(_chat.respondible, isTrue);
      expect(_chat.cabecera, 'Ana');
      expect(_chat.cuerpo, '¿vienes?');
    });

    test('grupo: «Grupo · Autor», el texto sin el autor y la foto del autor', () {
      expect(_grupo.esGrupo, isTrue);
      expect(_grupo.cabecera, 'Rockeros · Dani');
      expect(_grupo.cuerpo, 'temazo');
      expect(_grupo.foto, 'https://x/dani.png');
      expect(_grupo.nombreFoto, 'Dani');
      expect(_grupo.respondible, isTrue);
    });

    test('tolera lo nativo viejo (sin los campos nuevos)', () {
      final a = AvisoApp.desde({'tipo': 'mensaje', 'titulo': 'Ana', 'texto': 'hola', 'enlace': ''});
      expect(a.recientes, isEmpty);
      expect(a.convId, '');
      expect(a.respondible, isFalse);
      expect(a.cabecera, 'Ana');
      expect(a.cuerpo, 'hola');
      expect(a.linea, 'Ana · hola');
      final raro = AvisoApp.desde({'tipo': 'grupo', 'recientes': 'no es lista', 'conv_tipo': 'grupo'});
      expect(raro.recientes, isEmpty);
      expect(raro.esGrupo, isTrue);
      expect(MensajeReciente.desde({'ms': '15'}).ms, 15);
    });

    test('likes y etiquetas no se responden', () {
      expect(_etiqueta.respondible, isFalse);
      expect(_etiqueta.cabecera, 'Ana te etiquetó en su historia');
    });

    test('«Etiquetas» se puede apagar y viene encendido', () async {
      expect(AjustesNotificaciones.tipos.any((t) => t.clave == 'etiquetas'), isTrue);
      expect(await AjustesNotificaciones.leer('etiquetas'), isTrue);
    });
  });

  test('el enlace de una etiqueta lleva usuario y tipo', () {
    final d = DestinoAviso.leer(_etiqueta.enlace)!;
    expect(d.ir, 'etiqueta');
    expect(d.datos, {'usuario': 'ana', 'tipo': 'historia'});
  });
}
