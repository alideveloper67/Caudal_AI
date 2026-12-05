import 'package:caudal/nucleo/ahorro.dart';
import 'package:caudal/nucleo/ajustes.dart';
import 'package:caudal/nucleo/memoria_fondo.dart';
import 'package:caudal/nucleo/vida_app.dart';
import 'package:caudal/reproduccion/reproductor.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// «Ahorro» de batería y datos, menos memoria en segundo plano y la sesión para retomar tras un cierre.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ahorro automático', () {
    test('se enciende con 20 % o menos sin cargar, o con el ahorro del teléfono', () {
      expect(ahorroAutomatico(const EstadoBateria(nivel: 20)), isTrue);
      expect(ahorroAutomatico(const EstadoBateria(nivel: 21)), isFalse);
      expect(ahorroAutomatico(const EstadoBateria(nivel: 10, cargando: true)), isFalse);
      expect(ahorroAutomatico(const EstadoBateria(nivel: 90, ahorroSistema: true)), isTrue);
      expect(ahorroAutomatico(const EstadoBateria()), isFalse); // sin saber la batería, no
    });

    test('no parpadea en el borde: se apaga pasado el 25 %', () {
      expect(ahorroAutomatico(const EstadoBateria(nivel: 23), antes: true), isTrue);
      expect(ahorroAutomatico(const EstadoBateria(nivel: 26), antes: true), isFalse);
      expect(ahorroAutomatico(const EstadoBateria(nivel: 23)), isFalse);
    });

    test('Siempre y Nunca mandan sobre la batería', () {
      const baja = EstadoBateria(nivel: 5);
      const llena = EstadoBateria(nivel: 100, cargando: true);
      expect(ahorroActivo('siempre', llena), isTrue);
      expect(ahorroActivo('nunca', baja), isFalse);
      expect(ahorroActivo('automatico', baja), isTrue);
      expect(ahorroActivo('automatico', llena), isFalse);
    });

    test('lo que manda Android se lee (y lo raro no rompe)', () {
      final b = EstadoBateria.de({'nivel': 15, 'cargando': false, 'ahorro': true})!;
      expect((b.nivel, b.cargando, b.ahorroSistema), (15, false, true));
      expect(EstadoBateria.de('x'), isNull);
      expect(EstadoBateria.de({})!.nivel, -1);
    });

    test('se enciende solo con aviso discreto, sigue el ajuste y no avisa con «Siempre»', () async {
      SharedPreferences.setMockInitialValues({});
      final a = await Ajustes.cargar('prueba_ahorro');
      final ahorro = Ahorro.i;
      final avisos = <String>[];
      final sub = ahorro.avisos.listen(avisos.add);
      ahorro.vincular(a);
      ahorro.ponerBateria(const EstadoBateria(nivel: 80));
      expect(ahorro.activo, isFalse);
      ahorro.ponerBateria(const EstadoBateria(nivel: 15));
      expect(ahorro.activo, isTrue);
      expect(ahorro.porBateria, isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(avisos, hasLength(1));
      expect(avisos.single, contains('poca batería'));
      ahorro.ponerBateria(const EstadoBateria(nivel: 15, cargando: true));
      expect(ahorro.activo, isFalse);
      await a.poner(claveAhorro, 'nunca');
      ahorro.ponerBateria(const EstadoBateria(nivel: 5));
      expect(ahorro.activo, isFalse);
      await a.poner(claveAhorro, 'siempre');
      expect(ahorro.activo, isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(avisos, hasLength(1)); // elegido a mano: sin aviso
      await sub.cancel();
      ahorro.soltar();
      expect(ahorro.activo, isFalse);
    });
  });

  group('reproductor', () {
    test('con datos y ahorro, el sonido va en la calidad más ligera', () {
      expect(calidadAudioPara(conDatos: false, ahorro: true, wifi: 'maxima', datos: 'normal'), 'maxima');
      expect(calidadAudioPara(conDatos: true, ahorro: false, wifi: 'maxima', datos: 'normal'), 'normal');
      expect(calidadAudioPara(conDatos: true, ahorro: true, wifi: 'maxima', datos: 'normal'), 'ahorro');
    });

    test('el «ya no suena» del final de la canción no cuenta como pausa', () {
      const dur = Duration(minutes: 3);
      expect(esFinDeCancion(posicion: dur - const Duration(milliseconds: 300), duracion: dur), isTrue);
      expect(esFinDeCancion(posicion: dur, duracion: dur), isTrue);
      expect(esFinDeCancion(posicion: const Duration(minutes: 1), duracion: dur), isFalse);
      // sin duración conocida nunca (sería una pausa de verdad)
      expect(esFinDeCancion(posicion: Duration.zero, duracion: Duration.zero), isFalse);
    });

    test('en segundo plano la sesión se guarda más a menudo', () {
      expect(cadaGuardarSesion(fondo: true), lessThan(cadaGuardarSesion(fondo: false)));
      expect(cadaGuardarSesion(fondo: true), lessThanOrEqualTo(const Duration(seconds: 10)));
    });
  });

  group('memoria en segundo plano', () {
    test('topes de la caché de imágenes', () {
      expect(topeImagenes(ligero: false, fondo: false), (100 << 20, 1000));
      expect(topeImagenes(ligero: true, fondo: false), (48 << 20, 400));
      final (bytes, _) = topeImagenes(ligero: false, fondo: true);
      expect(bytes, lessThan(48 << 20));
    });

    testWidgets('al rato fuera de la app se vacía la caché de imágenes y al volver recupera su tope',
        (tester) async {
      final cache = PaintingBinding.instance.imageCache;
      MemoriaFondo.iniciar(() => false);
      expect(cache.maximumSizeBytes, 100 << 20);
      // una imagen ya decodificada en la caché
      final img = await tester.runAsync(() => createTestImage(width: 64, height: 64));
      cache.putIfAbsent('prueba', () => OneFrameImageStreamCompleter(SynchronousFuture(ImageInfo(image: img!))));
      expect(cache.currentSize, greaterThan(0));
      VidaApp.primerPlano.value = false;
      await tester.pump(esperaFondo - const Duration(seconds: 1));
      expect(cache.currentSize, greaterThan(0)); // salir un momento no vacía nada
      await tester.pump(const Duration(seconds: 2));
      expect(cache.currentSize, 0);
      expect(cache.maximumSizeBytes, lessThan(48 << 20));
      VidaApp.primerPlano.value = true;
      await tester.pump();
      expect(cache.maximumSizeBytes, 100 << 20);
    });
  });
}
