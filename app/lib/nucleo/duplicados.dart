/// Canciones repetidas en tu biblioteca, encontradas por cómo suenan (huella_acustica.dart).
///
/// Escucha los primeros 90 s de cada canción tuya con el ffmpeg de la app (mono, 5512 Hz), saca su
/// huella en otro hilo, la guarda en una caché aparte (huellas_acusticas.db, junto a la colección)
/// y agrupa las que suenan igual. Lo que está en el teléfono se analiza siempre; lo que solo suena
/// por internet, únicamente si la persona lo pide (hay que bajar un trozo de cada una).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'coleccion.dart';
import 'huella_acustica.dart';

/// Huellas ya calculadas (para no volver a escuchar cada canción). Base aparte de la colección.
class CacheHuellas {
  CacheHuellas._(this.db);
  final Database db;

  static Future<CacheHuellas> abrir(String ruta) async {
    // en memoria, una base propia (no la de la colección, que también puede estar en memoria)
    final db = await openDatabase(ruta, singleInstance: ruta != inMemoryDatabasePath);
    await db.execute('CREATE TABLE IF NOT EXISTS huellas (clave TEXT PRIMARY KEY, version INTEGER, '
        'duracion REAL, contorno TEXT, huella TEXT, origen TEXT, fecha REAL)');
    return CacheHuellas._(db);
  }

  /// La caché junto a la base de la colección (o en memoria si la colección lo está).
  static Future<CacheHuellas> junto(Coleccion col) {
    final corte = col.ruta.lastIndexOf(RegExp(r'[\\/]'));
    final enMemoria = col.ruta == inMemoryDatabasePath || corte < 0;
    return abrir(enMemoria ? inMemoryDatabasePath : '${col.ruta.substring(0, corte)}/huellas_acusticas.db');
  }

  Future<void> guardar(String clave, double duracion, List<List<double>> contorno, Uint32List huella,
      String origen) async {
    await db.insert(
        'huellas',
        {
          'clave': clave, 'version': HuellaAcustica.version, 'duracion': duracion,
          'contorno': jsonEncode(contorno), 'huella': huellaATexto(huella), 'origen': origen,
          'fecha': DateTime.now().millisecondsSinceEpoch / 1000.0,
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// {duracion, contorno, huella, origen} o null (también si es de otra versión).
  Future<({double duracion, DatosHuella datos, String origen})?> leer(String clave) async {
    final f = await db.query('huellas', where: 'clave = ? AND version = ?', whereArgs: [clave, HuellaAcustica.version]);
    if (f.isEmpty) return null;
    return _deFila(f.first);
  }

  static ({double duracion, DatosHuella datos, String origen})? _deFila(Map<String, Object?> f) {
    try {
      final contorno = [
        for (final fila in jsonDecode('${f['contorno']}') as List)
          [for (final v in fila as List) (v as num).toDouble()],
      ];
      return (
        duracion: (f['duracion'] as num?)?.toDouble() ?? 0,
        datos: DatosHuella(huellaDeTexto('${f['huella']}'), contorno),
        origen: '${f['origen'] ?? ''}',
      );
    } catch (_) {
      return null;
    }
  }

  Future<Set<String>> claves() async =>
      {for (final f in await db.query('huellas', columns: ['clave'])) '${f['clave']}'};

  Future<void> olvidar(String clave) => db.delete('huellas', where: 'clave = ?', whereArgs: [clave]);

  Future<void> cerrar() => db.close();
}

/// Decodifica los primeros [HuellaAcustica.segundos] de [origen] a mono 5512 Hz (null si no se pudo).
typedef Decodificador = Future<Float64List?> Function(String origen);

/// Con el ffmpeg de la app (igual que el analizador de ritmo).
Future<Float64List?> decodificarConFfmpeg(String origen) async {
  if (kIsWeb) return null;
  File? salida;
  try {
    final tmp = await getTemporaryDirectory();
    salida = File('${tmp.path}/huella_${origen.hashCode.abs()}_${DateTime.now().microsecondsSinceEpoch}.raw');
    final sesion = await FFmpegKit.executeWithArguments([
      '-y', '-v', 'error', '-t', '${HuellaAcustica.segundos}', '-i', origen,
      '-vn', '-ac', '1', '-ar', '${HuellaAcustica.hz}', '-f', 's16le', salida.path,
    ]);
    if (!ReturnCode.isSuccess(await sesion.getReturnCode()) || !await salida.exists()) return null;
    final bytes = await salida.readAsBytes();
    final n = bytes.length ~/ 2;
    final datos = ByteData.sublistView(bytes);
    final m = Float64List(n);
    for (var i = 0; i < n; i++) {
      m[i] = datos.getInt16(i * 2, Endian.little) / 32768.0;
    }
    return m;
  } catch (_) {
    return null;
  } finally {
    try {
      await salida?.delete();
    } catch (_) {}
  }
}

DatosHuella? _analizarEnHilo(Float64List m) => analizarMuestras(m);

List<GrupoDuplicados> _agruparEnHilo(List<ItemHuella> items) => agrupar(items);

/// Un miembro de un grupo, listo para enseñar.
class MiembroDuplicado {
  MiembroDuplicado({required this.pista, required this.accion, required this.parecido, required this.esArchivo});

  final Json pista;

  /// 'conservar', 'quitar' (misma grabación) u 'otra_version' (decide la persona).
  final String accion;

  /// Cuánto se parece a la que se propone conservar (0..1; 1 para esa misma).
  final double parecido;
  final bool esArchivo;

  String get clave => '${pista['clave'] ?? ''}';
  bool get conservar => accion == 'conservar';
  bool get mismaGrabacion => accion == 'quitar';
}

class GrupoVista {
  GrupoVista(this.miembros, this.mejorParecido);
  final List<MiembroDuplicado> miembros;
  final double mejorParecido;
}

/// Junta las canciones tuyas: descargas de audio, Tus me gusta y tus listas (sin repetir).
Future<List<Json>> cancionesTuyas(Coleccion col) async {
  final vistas = <String>{};
  final salida = <Json>[];
  void poner(Json p) {
    final c = '${p['clave'] ?? ''}';
    if (c.isNotEmpty && vistas.add(c)) salida.add(p);
  }

  for (final p in await col.descargadas(soloAudio: true)) {
    poner(p);
  }
  for (final p in await col.listaMeGusta()) {
    poner(p);
  }
  for (final l in await col.listas()) {
    final id = (l['id'] as num?)?.toInt();
    if (id == null) continue;
    for (final p in await col.pistasDeLista(id)) {
      poner(p);
    }
  }
  return salida;
}

/// El archivo del teléfono de una canción (descargada o con copia local), o null.
String? archivoLocal(Coleccion col, Json p) {
  final a = '${p['archivo'] ?? ''}';
  if (a.isNotEmpty && !a.startsWith('http') && col.estaDescargada(p)) return a;
  final copia = col.copiaLocal('${p['video_id'] ?? ''}')?['archivo'];
  if (copia is String && copia.isNotEmpty && !copia.startsWith('http')) return copia;
  return null;
}

/// Busca repetidas en segundo plano y avisa del avance.
class BuscadorDuplicados extends ChangeNotifier {
  BuscadorDuplicados(this.col, {Decodificador? decodificar, Future<CacheHuellas> Function()? abrirCache,
      this.analizarEnHilo = true})
      : _decodificar = decodificar ?? decodificarConFfmpeg,
        _abrirCache = abrirCache ?? (() => CacheHuellas.junto(col));

  final Coleccion col;
  final Decodificador _decodificar;
  final Future<CacheHuellas> Function() _abrirCache;

  /// En las pruebas se calcula aquí mismo (sin otro hilo).
  final bool analizarEnHilo;

  bool trabajando = false;
  String fase = '';
  int hechas = 0, total = 0, fallidas = 0;
  List<GrupoVista>? grupos;
  int analizadas = 0, soloInternet = 0;
  bool _cancelar = false;

  void cancelar() => _cancelar = true;

  Future<DatosHuella?> _analizar(Float64List m) async =>
      analizarEnHilo ? compute(_analizarEnHilo, m) : _analizarEnHilo(m);

  /// Escucha lo que falte y agrupa. [origenInternet]: cómo llegar al audio de lo que solo está en
  /// internet (si es null, esas canciones no se escuchan).
  Future<void> buscar({Future<String?> Function(Json pista)? origenInternet}) async {
    if (trabajando) return;
    trabajando = true;
    _cancelar = false;
    hechas = fallidas = 0;
    fase = 'Mirando tu biblioteca…';
    notifyListeners();
    final cache = await _abrirCache();
    try {
      final todas = await cancionesTuyas(col);
      final yaHechas = await cache.claves();
      final porHacer = <(Json, String?)>[];
      soloInternet = 0;
      for (final p in todas) {
        final local = archivoLocal(col, p);
        if (local == null) soloInternet++;
        if (yaHechas.contains('${p['clave']}')) continue;
        if (local != null || origenInternet != null) porHacer.add((p, local));
      }
      total = porHacer.length;
      fase = 'Escuchando canciones';
      notifyListeners();
      for (final (p, local) in porHacer) {
        if (_cancelar) break;
        final origen = local ?? await origenInternet!(p);
        DatosHuella? d;
        if (origen != null) {
          final m = await _decodificar(origen);
          if (m != null) d = await _analizar(m);
        }
        if (d == null) {
          fallidas++;
        } else {
          final dur = (p['duracion'] as num?)?.toDouble() ?? 0;
          await cache.guardar('${p['clave']}', dur, d.contorno, d.huella, local != null ? 'archivo' : 'internet');
        }
        hechas++;
        notifyListeners();
      }
      fase = 'Comparando';
      notifyListeners();
      final items = <ItemHuella>[];
      for (final p in todas) {
        final c = await cache.leer('${p['clave']}');
        if (c == null) continue;
        items.add(ItemHuella(
          clave: '${p['clave']}',
          huella: c.datos.huella,
          contorno: c.datos.contorno,
          duracion: ((p['duracion'] as num?)?.toDouble() ?? 0) > 0 ? (p['duracion'] as num).toDouble() : c.duracion,
          tituloN: tituloNormal(p),
          pista: {...p, 'archivo': ?archivoLocal(col, p)},
        ));
      }
      analizadas = items.length;
      final crudos = analizarEnHilo ? await compute(_agruparEnHilo, items) : _agruparEnHilo(items);
      grupos = vistaDeGrupos(crudos, items, meGusta: col.meGusta);
      fase = '';
    } finally {
      await cache.cerrar();
      trabajando = false;
      notifyListeners();
    }
  }
}

/// Los grupos con lo que se propone para cada canción (la que se conserva primero).
List<GrupoVista> vistaDeGrupos(List<GrupoDuplicados> grupos, List<ItemHuella> items,
    {bool Function(String clave)? meGusta}) {
  final salida = <GrupoVista>[];
  for (final g in grupos) {
    final (mejor, acciones) = proponer(g, items, meGusta: meGusta);
    final miembros = <MiembroDuplicado>[];
    for (final (i, accion) in acciones) {
      final par = i == mejor
          ? 1.0
          : g.entre(i, mejor) ??
              [for (final e in g.parecidos.entries) if (e.key.$1 == i || e.key.$2 == i) e.value.parecido]
                  .fold<double>(0, (a, b) => a > b ? a : b);
      miembros.add(MiembroDuplicado(
        pista: items[i].pista,
        accion: accion,
        parecido: par,
        esArchivo: '${items[i].pista['archivo'] ?? ''}'.isNotEmpty,
      ));
    }
    miembros.sort((a, b) => a.conservar ? -1 : (b.conservar ? 1 : b.parecido.compareTo(a.parecido)));
    salida.add(GrupoVista(miembros, g.mejorParecido));
  }
  return salida;
}
