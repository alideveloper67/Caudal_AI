// Avisos de música nueva (supabase/musica_nueva_avisos.sql): el interruptor «Música nueva» y a dónde lleva
// tocar el aviso (avisos_enlace.dart → Comunidad con lo recomendado arriba).
import 'package:caudal/nucleo/ajustes.dart';
import 'package:caudal/nucleo/coleccion.dart';
import 'package:caudal/nucleo/cuentas.dart';
import 'package:caudal/nucleo/descargas.dart';
import 'package:caudal/nucleo/notificaciones.dart';
import 'package:caudal/nucleo/streams.dart';
import 'package:caudal/reproduccion/reproductor.dart';
import 'package:caudal/ui/avisos_enlace.dart';
import 'package:caudal/ui/paginas/subir_musica_comunidad.dart';
import 'package:caudal/ui/servicios.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Coleccion extends ChangeNotifier implements Coleccion {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Streams implements Streams {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Descargas extends ChangeNotifier implements GestorDescargas {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Reproductor implements Reproductor {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<Servicios> _servicios() async => Servicios(
      cuenta: Cuenta(id: 'yo', usuario: 'yo', nombre: 'Yo', sesion: null),
      ajustes: await Ajustes.cargar('prueba'),
      coleccion: _Coleccion(),
      reproductor: _Reproductor(),
      streams: _Streams(),
      descargas: _Descargas(),
      cerrarSesion: () async {},
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('«Música nueva» está en Ajustes › Notificaciones y viene encendido', () async {
    final t = AjustesNotificaciones.tipos.where((t) => t.clave == 'musica').toList();
    expect(t, hasLength(1));
    expect(t.first.titulo, 'Música nueva');
    expect(t.first.defecto, isTrue);
    expect(await AjustesNotificaciones.leer('musica'), isTrue);
    await AjustesNotificaciones.guardar('musica', false);
    expect(await AjustesNotificaciones.leer('musica'), isFalse);
    // lo nativo (AjustesAviso.kt) lo lee como flutter.caudal_notif_musica
    expect(AjustesNotificaciones.clave('musica'), 'caudal_notif_musica');
  });

  group('al tocar el aviso', () {
    Future<Widget?> ir(String enlace) async => paginaDeAviso(await _servicios(), DestinoAviso.leer(enlace)!);

    test('una canción: Comunidad con esa canción arriba', () async {
      final p = await ir('caudal://aviso?ir=musica&id=abc-123&usuario=beto');
      expect(p, isA<ComunidadPagina>());
      expect((p! as ComunidadPagina).destacar, 'abc-123');
      expect((p as ComunidadPagina).de, 'beto');
    });

    test('varias de una persona: lo nuevo de esa persona', () async {
      final p = await ir('caudal://aviso?ir=musica&usuario=beto') as ComunidadPagina?;
      expect(p!.destacar, isNull);
      expect(p.de, 'beto');
    });

    test('el resumen del día o varias personas: Comunidad sin nada arriba', () async {
      final p = await ir('caudal://aviso?ir=musica') as ComunidadPagina?;
      expect(p!.destacar, isNull);
      expect(p.de, isNull);
    });
  });
}
