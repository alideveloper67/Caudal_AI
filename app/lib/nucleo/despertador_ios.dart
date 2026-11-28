// El despertador del iPhone con Caudal cerrado.
//
// En Android la alarma la toca el sistema (AlarmManager + Despertador.kt) aunque la app esté
// cerrada. iOS no deja eso a una app instalada por AltStore: lo único que suena con la app cerrada
// es un aviso programado, con un sonido de hasta 30 s guardado en la app (Library/Sounds). Así que:
//
// * Cada alarma se convierte en avisos programados (CaudalAlarma, AppDelegate.swift): el de la hora
//   y 5 repeticiones cada 30 s, para que siga sonando unos 3 minutos si no se toca.
// * Su sonido son los primeros 29 s de SU canción (convertidos aquí con ffmpeg a WAV); si no hay
//   canción descargada, el sonido de aviso del iPhone.
// * El aviso trae «Posponer» y «Apagar». Al tocarlo se abre Caudal y la canción suena entera, con la
//   subida de volumen de siempre (DespertadorControl.sonarEnApp).
// * Con Caudal abierto (o sonando de fondo) la alarma la toca la app, como hasta ahora; los avisos
//   de esa alarma se callan en cuanto empieza.
//
// iOS respeta el interruptor de silencio y «No molestar» con estos avisos: eso se dice en pantalla.

import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'despertador.dart';

class DespertadorIOS {
  DespertadorIOS._();

  static const _canal = MethodChannel('caudal/alarma_ios');

  static bool get disponible => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// iOS guarda como mucho 64 avisos pendientes por app; cada vez son 6 (el de la hora y 5
  /// repeticiones), así que caben 10 próximas veces. Se rehacen cada vez que se abre Caudal.
  static const maximoVeces = 10;

  /// Repeticiones tras el primer aviso (cada [cadaSegundos]).
  static const repeticiones = 5;
  static const cadaSegundos = 30;

  /// Las próximas veces que suena cada alarma activa (de la más cercana a la más lejana), como las
  /// entiende el lado nativo. [sonidos]: id de la alarma → nombre del archivo en Library/Sounds.
  static List<Map<String, dynamic>> avisos(List<Alarma> alarmas, DateTime ahora, Map<String, String> sonidos,
      {int maximo = maximoVeces}) {
    final veces = <(Alarma, DateTime)>[];
    for (final a in alarmas) {
      if (!a.activa) continue;
      if (a.pospuestaHasta > ahora.millisecondsSinceEpoch) {
        veces.add((a, DateTime.fromMillisecondsSinceEpoch(a.pospuestaHasta)));
      }
      for (var d = 0; d <= 7; d++) {
        final c = DateTime(ahora.year, ahora.month, ahora.day + d, a.hora, a.minuto);
        if (!c.isAfter(ahora)) continue;
        if (a.dias.isEmpty || a.dias.contains(c.weekday)) {
          veces.add((a, c));
          if (a.dias.isEmpty) break; // la de «una vez» suena una sola vez
        }
      }
    }
    veces.sort((x, y) => x.$2.compareTo(y.$2));
    return [
      for (final (a, c) in veces.take(maximo))
        {
          'id': a.id,
          'cuando': c.millisecondsSinceEpoch,
          'titulo': a.etiqueta.trim().isEmpty ? 'Despertador' : a.etiqueta.trim(),
          'cuerpo': '${a.textoHora} · toca para seguir con tu canción',
          'sonido': sonidos[a.id] ?? '',
          'posponer': a.posponer,
          'repeticiones': repeticiones,
          'cada': cadaSegundos,
        },
    ];
  }

  static const _clavePuestas = 'alarma_ios_puestas';

  /// Cómo se recuerda la vez programada de una alarma de «una vez» o pospuesta: si cambia algo de
  /// la alarma, ya no es la misma vez.
  static String _firma(Alarma a, DateTime cuando) =>
      '${cuando.millisecondsSinceEpoch}|${a.hora}|${a.minuto}|${a.pospuestaHasta}';

  /// Las de «una vez» y las pospuestas cuya vez programada ya pasó sin que la app la apagara (sonó
  /// por aviso con Caudal cerrado): hay que dejarlas como tras sonar ([trasSonar]), o la de «una
  /// vez» volvería a sonar al día siguiente.
  @visibleForTesting
  static Set<String> yaSonaronDe(Map<String, String> puestas, List<Alarma> alarmas, DateTime ahora) {
    final salida = <String>{};
    for (final a in alarmas) {
      if (!a.activa || (a.dias.isNotEmpty && a.pospuestaHasta == 0)) continue;
      final f = puestas[a.id];
      if (f == null) continue;
      final cuando = int.tryParse(f.split('|').first) ?? 0;
      if (cuando <= 0 || cuando > ahora.millisecondsSinceEpoch) continue;
      if (f != _firma(a, DateTime.fromMillisecondsSinceEpoch(cuando))) continue; // la cambiaron después
      salida.add(a.id);
    }
    return salida;
  }

  static Future<Set<String>> yaSonaron(List<Alarma> alarmas, DateTime ahora) async {
    try {
      final p = await SharedPreferences.getInstance();
      final crudo = p.getStringList(_clavePuestas) ?? const [];
      final puestas = {
        for (final l in crudo)
          if (l.contains('=')) l.substring(0, l.indexOf('=')): l.substring(l.indexOf('=') + 1),
      };
      return yaSonaronDe(puestas, alarmas, ahora);
    } catch (_) {
      return const {};
    }
  }

  /// Anota la primera vez programada de las de «una vez» y las pospuestas.
  static Future<void> _anotar(List<Alarma> alarmas, List<Map<String, dynamic>> avisos) async {
    try {
      final primeras = <String, int>{};
      for (final x in avisos) {
        primeras.putIfAbsent('${x['id']}', () => x['cuando'] as int);
      }
      final lineas = <String>[
        for (final a in alarmas)
          if (a.activa && (a.dias.isEmpty || a.pospuestaHasta > 0) && primeras[a.id] != null)
            '${a.id}=${_firma(a, DateTime.fromMillisecondsSinceEpoch(primeras[a.id]!))}',
      ];
      final p = await SharedPreferences.getInstance();
      await p.setStringList(_clavePuestas, lineas);
    } catch (_) {}
  }

  /// La carpeta de sonidos de avisos de la app (Library/Sounds): solo de ahí los toma iOS.
  static Future<Directory> _carpeta() async {
    final lib = await getLibraryDirectory();
    final d = Directory(p.join(lib.path, 'Sounds'));
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  /// Deja listos los 29 primeros segundos de [archivo] como sonido de aviso. Devuelve el nombre
  /// del archivo (lo que pide el aviso) o '' si no se pudo. Si ya estaba hecho, no lo repite.
  static Future<String> prepararSonido(String archivo) async {
    if (!disponible || archivo.isEmpty || !File(archivo).existsSync()) return '';
    try {
      final carpeta = await _carpeta();
      final nombre = 'caudal_alarma_${sha1.convert(archivo.codeUnits).toString().substring(0, 16)}.wav';
      final destino = p.join(carpeta.path, nombre);
      if (File(destino).existsSync() && File(destino).lengthSync() > 10000) return nombre;
      // entra suave (como la subida de volumen) y no corta en seco al final
      for (final filtro in const [
        ['-af', 'afade=t=in:d=4,afade=t=out:st=27:d=2'],
        <String>[], // si este ffmpeg no trae afade, sin filtros
      ]) {
        final s = await FFmpegKit.executeWithArguments([
          '-y', '-hide_banner', '-loglevel', 'error', '-i', archivo, '-vn', '-t', '29',
          ...filtro, '-ac', '2', '-ar', '44100', '-c:a', 'pcm_s16le', destino,
        ]);
        if (ReturnCode.isSuccess(await s.getReturnCode()) && File(destino).existsSync()) return nombre;
      }
    } catch (e) {
      debugPrint('Despertador iPhone: no se pudo preparar el sonido ($e)');
    }
    return '';
  }

  /// Borra los sonidos que ya no usa ninguna alarma.
  static Future<void> limpiar(Set<String> usados) async {
    try {
      final carpeta = await _carpeta();
      await for (final f in carpeta.list()) {
        final n = p.basename(f.path);
        if (f is File && n.startsWith('caudal_alarma_') && !usados.contains(n)) await f.delete();
      }
    } catch (_) {}
  }

  /// Pide permiso de avisos (la primera vez sale la pregunta de iOS). true si se puede avisar.
  static Future<bool> permiso() async {
    if (!disponible) return false;
    try {
      return await _canal.invokeMethod<bool>('permiso') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Cambia todos los avisos de Caudal por estos ([alarmas]: de las que salen).
  static Future<void> programar(List<Map<String, dynamic>> avisos, {List<Alarma> alarmas = const []}) async {
    if (!disponible) return;
    await _anotar(alarmas, avisos);
    try {
      await _canal.invokeMethod('programar', avisos);
    } catch (e) {
      debugPrint('Despertador iPhone: no se pudieron programar los avisos ($e)');
    }
  }

  /// La alarma [id] ya suena en la app: fuera sus avisos y repeticiones de ahora.
  static Future<void> callar(String id) async {
    if (!disponible) return;
    try {
      await _canal.invokeMethod('callar', id);
    } catch (_) {}
  }

  /// Si se abrió Caudal tocando un aviso de alarma: (id, cuándo sonó), una sola vez; o null.
  static Future<(String, DateTime)?> consumirTocada() async {
    if (!disponible) return null;
    try {
      final m = await _canal.invokeMethod<Map>('consumirTocada');
      final id = '${m?['id'] ?? ''}';
      if (id.isEmpty) return null;
      return (id, DateTime.fromMillisecondsSinceEpoch((m?['cuando'] as num?)?.toInt() ?? 0));
    } catch (_) {
      return null;
    }
  }
}
