// Lo que se llevó al iPhone para que vaya como en Android: motor de respaldo (AVPlayer), vigía de
// memoria, cierres nativos, despertador con Caudal cerrado y versiones anteriores en .ipa.

import 'package:caudal/nucleo/despertador.dart';
import 'package:caudal/nucleo/despertador_ios.dart';
import 'package:caudal/nucleo/diagnostico.dart';
import 'package:caudal/nucleo/salidas_android.dart';
import 'package:caudal/nucleo/streams.dart';
import 'package:caudal/nucleo/version.dart';
import 'package:caudal/reproduccion/motor_eleccion.dart';
import 'package:caudal/reproduccion/vigia_proceso.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http_parser/http_parser.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

AudioOnlyStreamInfo _audio(int itag, String codec, int bps) => AudioOnlyStreamInfo(
      VideoId('dQw4w9WgXcQ'),
      itag,
      Uri.parse('https://x/$itag'),
      StreamContainer.parse(codec.startsWith('opus') ? 'webm' : 'mp4'),
      FileSize(1000),
      Bitrate(bps),
      codec,
      '',
      const [],
      MediaType('audio', codec.startsWith('opus') ? 'webm' : 'mp4'),
      null,
    );

/// Una pila de iOS como la escribe backtrace_symbols_fd.
const _pilaMpv = 'cuando=1764300000\nsenal=11\n'
    '0   libsystem_kernel.dylib              0x00000001e0a1b2c3 __pthread_kill + 8\n'
    '1   libsystem_c.dylib                   0x00000001b2b3c4d5 abort + 180\n'
    '2   Mpv                                 0x00000001044f2c10 mpv_command + 40\n'
    '3   Runner                              0x0000000102a0b0c0 main + 64\n';

void main() {
  group('motor de respaldo en iPhone', () {
    test('un fallo dentro del libmpv de iOS cuenta como fallo del motor', () {
      expect(FalloNativo(DateTime(2026), _pilaMpv).delMotor, isTrue);
      expect(FalloNativo(DateTime(2026), '2 Avcodec 0x01 ff_h264_decode + 8').delMotor, isTrue);
      expect(FalloNativo(DateTime(2026), '2 AudioToolbox 0x01 AudioQueueStart + 8').delMotor, isTrue);
      expect(FalloNativo(DateTime(2026), '2 Runner 0x01 algo_nuestro + 8').delMotor, isFalse);
    });

    test('tras un fallo del motor, el iPhone pasa a su respaldo hasta la próxima versión', () {
      final ahora = DateTime(2026, 11, 28, 12);
      final (motor, por, respaldo) = EleccionMotor.decidir(
        ajuste: 'automatico',
        version: '2.8.0',
        respaldoEn: null,
        fallos: [FalloNativo(ahora.subtract(const Duration(hours: 2)), _pilaMpv)],
        ahora: ahora,
      );
      expect(motor, MotorSonido.android);
      expect(por, isNotEmpty);
      expect(respaldo, '2.8.0');
    });

    test('el diagnóstico de arranque no llama «traba» a un cierre del motor del iPhone', () {
      expect(clasificarArranque('fallo_nativo', 'en_pantalla', _pilaMpv), TipoArranque.cierreMotor);
      // la cerró la persona con la app de fondo: no cuenta
      expect(clasificarArranque('usuario', 'fondo', ''), TipoArranque.noCuenta);
    });

    test('el respaldo de iPhone pide AAC: Opus/WebM no lo abre AVPlayer', () {
      final opus = _audio(251, 'opus', 160000);
      final aac = _audio(140, 'mp4a.40.2', 130000);
      expect(Streams.elegirAudio([opus, aac])!.tag, 251);
      expect(Streams.elegirAudio([opus, aac], soloAac: true)!.tag, 140);
      // sin AAC: null, y el reproductor usa la pista mezclada (también AAC)
      expect(Streams.elegirAudio([opus], soloAac: true), isNull);
    });
  });

  group('vigía en iPhone', () {
    test('con poca memoria libre antes de que iOS cierre la app, renueva; si reincide, respaldo', () {
      var t = DateTime(2026, 11, 28, 12);
      final v = VigiaProceso(reloj: () => t);
      const bien = MuestraProceso(mapas: -1, hilos: 120, rssKb: 300 * 1024, disponibleKb: 900 * 1024);
      const justa = MuestraProceso(mapas: -1, hilos: 120, rssKb: 1200 * 1024, disponibleKb: 100 * 1024);
      expect(v.mirar(bien).$1, AccionVigia.nada);
      expect(v.mirar(justa).$1, AccionVigia.renovar);
      t = t.add(const Duration(minutes: 2));
      expect(v.mirar(justa).$1, AccionVigia.respaldo);
    });

    test('lee la muestra del iPhone (sin mapas)', () {
      final m = MuestraProceso.de({'mapas': -1, 'hilos': 150, 'rss_kb': 250000, 'disponible_kb': 800000})!;
      expect(m.disponibleKb, 800000);
      expect(m.toString(), contains('libre='));
      expect(MuestraProceso.de({'mapas': -1, 'hilos': -1, 'rss_kb': -1}), isNull);
    });
  });

  group('cierres del iPhone', () {
    test('la huella de un fallo de iOS es su framework, no las librerías del sistema', () {
      expect(SalidasAndroid.libreria(_pilaMpv), 'Mpv');
      expect(SalidasAndroid.libreria('#00 pc 0001 /lib/arm64/libmpv.so (x+1)'), 'libmpv.so');
    });

    test('un cierre con la música sonando se informa; uno sin música, no', () {
      expect(SalidasAndroid.merece({'motivo': 'cierre_sonando', 'sonaba': true, 'importancia': 'fondo'}), isTrue);
      expect(SalidasAndroid.merece({'motivo': 'fallo_nativo', 'sonaba': false, 'importancia': 'fondo'}), isTrue);
      expect(SalidasAndroid.merece({'motivo': 'sistema', 'sonaba': false, 'importancia': 'fondo'}), isFalse);
    });
  });

  group('despertador del iPhone', () {
    final ahora = DateTime(2026, 11, 28, 22, 0); // sábado

    test('cada alarma activa da sus próximas veces, de la más cercana a la más lejana', () {
      final diaria = const Alarma(id: 'a', hora: 7, minuto: 30, dias: {1, 2, 3, 4, 5, 6, 7});
      final unaVez = const Alarma(id: 'b', hora: 23, minuto: 0, dias: {});
      const apagada = Alarma(id: 'c', activa: false);
      final l = DespertadorIOS.avisos([diaria, unaVez, apagada], ahora, {'a': 'caudal_alarma_x.wav'});
      expect(l.first['id'], 'b'); // hoy a las 23:00
      expect(DateTime.fromMillisecondsSinceEpoch(l.first['cuando'] as int), DateTime(2026, 11, 28, 23));
      expect(l.where((x) => x['id'] == 'b').length, 1); // la de «una vez», una sola vez
      expect(l.where((x) => x['id'] == 'c'), isEmpty);
      expect(l.length, 8); // la diaria 7 días (hoy ya pasó) + la de «una vez»
      // iOS guarda 64 avisos como mucho (6 por vez): nunca más de maximoVeces
      final muchas = [for (var i = 0; i < 5; i++) Alarma(id: 'm$i', hora: 6 + i, dias: const {1, 2, 3, 4, 5, 6, 7})];
      expect(DespertadorIOS.avisos(muchas, ahora, const {}).length, DespertadorIOS.maximoVeces);
      expect(l.firstWhere((x) => x['id'] == 'a')['sonido'], 'caudal_alarma_x.wav');
      expect(l.first['sonido'], ''); // sin canción: el sonido del iPhone
      for (var i = 1; i < l.length; i++) {
        expect((l[i]['cuando'] as int) >= (l[i - 1]['cuando'] as int), isTrue);
      }
    });

    test('la pospuesta suena a su hora nueva', () {
      final p = DateTime(2026, 11, 28, 22, 9);
      final a = Alarma(id: 'a', hora: 7, minuto: 0, pospuestaHasta: p.millisecondsSinceEpoch);
      final l = DespertadorIOS.avisos([a], ahora, const {});
      expect(DateTime.fromMillisecondsSinceEpoch(l.first['cuando'] as int), p);
    });

    test('la de «una vez» que sonó por aviso con Caudal cerrado se apaga al volver', () {
      const a = Alarma(id: 'b', hora: 7, minuto: 0, dias: {});
      final vez = DateTime(2026, 11, 29, 7);
      final puestas = {'b': '${vez.millisecondsSinceEpoch}|7|0|0'};
      // antes de la hora: aún no
      expect(DespertadorIOS.yaSonaronDe(puestas, [a], DateTime(2026, 11, 29, 6)), isEmpty);
      // después: sí
      expect(DespertadorIOS.yaSonaronDe(puestas, [a], DateTime(2026, 11, 29, 8)), {'b'});
      // si la cambiaron después de programarla, no es la misma vez
      const cambiada = Alarma(id: 'b', hora: 8, minuto: 0, dias: {});
      expect(DespertadorIOS.yaSonaronDe(puestas, [cambiada], DateTime(2026, 11, 29, 8)), isEmpty);
      // las de todos los días no se apagan
      const diaria = Alarma(id: 'b', hora: 7, minuto: 0, dias: {1, 2, 3, 4, 5, 6, 7});
      expect(DespertadorIOS.yaSonaronDe(puestas, [diaria], DateTime(2026, 11, 29, 8)), isEmpty);
    });
  });

  test('en iPhone, «volver a una versión anterior» ofrece el .ipa', () {
    Map rel(String v, {bool ipa = true}) => {
          'tag_name': 'movil-v$v',
          'published_at': '2026-11-20T10:00:00Z',
          'assets': [
            {'name': 'Caudal-$v.apk', 'browser_download_url': 'https://x/$v.apk'},
            if (ipa) {'name': 'Caudal-$v.ipa', 'browser_download_url': 'https://x/$v.ipa'},
          ],
        };
    final l = anterioresDe([rel('2.7.0'), rel('2.6.0', ipa: false), rel('2.5.0')], actual: '2.8.0', ios: true);
    expect(l.map((v) => v.version), ['2.7.0', '2.5.0']);
    expect(l.first.apk, 'https://x/2.7.0.ipa');
    final android = anterioresDe([rel('2.7.0')], actual: '2.8.0', ios: false, abi: 'arm64');
    expect(android.first.apk, 'https://x/2.7.0.apk');
  });
}
