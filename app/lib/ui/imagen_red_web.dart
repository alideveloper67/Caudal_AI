import 'dart:async';
import 'dart:js_interop';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:web/web.dart' as web;

import 'imagen_candidatos_web.dart';

/// Las imágenes de internet en la versión web: prueba la dirección original y,
/// si no sale, sus alternativas y /api/imagen (ver imagen_candidatos_web.dart).
/// Siempre termina: con una imagen o con un error que el widget convierte en su
/// relleno (nunca una imagen rota ni una espera eterna).
ImageProvider proveedorWeb(String url) => ImagenWeb(url);

@immutable
class ImagenWeb extends ImageProvider<ImagenWeb> {
  const ImagenWeb(this.url);

  final String url;

  @override
  Future<ImagenWeb> obtainKey(ImageConfiguration configuration) => SynchronousFuture<ImagenWeb>(this);

  @override
  ImageStreamCompleter loadImage(ImagenWeb key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(
        codec: _cargar(decode),
        scale: 1,
        debugLabel: url,
        informationCollector: () => [DiagnosticsProperty<String>('Imagen', url)],
      );

  Future<ui.Codec> _cargar(ImageDecoderCallback decode) async {
    Object? ultimo;
    final host = hostDe(url);
    var fallos = 0;
    final noExisten = <String>{};
    for (final c in candidatosImagen(url, hostDificil: _dificiles.contains(host))) {
      // si la original no existe (404), tampoco por el servidor
      if (c.startsWith('/api/imagen?') && noExisten.any((n) => c == porServidor(n))) continue;
      try {
        final bytes = await _bajar(c);
        final codec = await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
        if (fallos > 0 && !c.startsWith('/api/')) _dificiles.remove(host);
        return codec;
      } on _NoExiste {
        noExisten.add(c);
        ultimo = 'no existe: $c';
      } catch (e) {
        ultimo = e;
        // el sitio de la imagen falla (429, CORS, certificado): la próxima va directo por el servidor
        if (c == url || c == url.replaceFirst('http://', 'https://')) {
          fallos++;
          if (_dificiles.length > 200) _dificiles.clear();
          _dificiles.add(host);
        }
      }
    }
    throw Exception('No se pudo cargar la imagen $url ($ultimo)');
  }

  @override
  bool operator ==(Object other) => other is ImagenWeb && other.url == url;

  @override
  int get hashCode => url.hashCode;

  @override
  String toString() => 'ImagenWeb("$url")';
}

/// Sitios que ya fallaron en esta visita (sus imágenes van primero por /api/imagen).
final Set<String> _dificiles = {};

/// Lo último bajado (varias vistas piden la misma carátula a distintos tamaños).
final Map<String, Uint8List> _bytes = {};
int _bytesTotal = 0;
const _bytesMaximo = 48 * 1024 * 1024;

class _NoExiste implements Exception {}

Future<Uint8List> _bajar(String url) async {
  final ya = _bytes.remove(url);
  if (ya != null) {
    _bytes[url] = ya; // al final: la más reciente
    return ya;
  }
  final control = web.AbortController();
  final reloj = Timer(const Duration(seconds: 12), () => control.abort());
  try {
    final r = await web.window
        .fetch(
          url.toJS,
          web.RequestInit(
            // sin decir desde qué web se pide: algunos sitios lo usan para frenar o negar la imagen
            referrerPolicy: 'no-referrer',
            credentials: 'omit',
            signal: control.signal,
          ),
        )
        .toDart;
    if (r.status == 404 || r.status == 410) throw _NoExiste();
    if (!r.ok) throw Exception('HTTP ${r.status}');
    final tipo = (r.headers.get('content-type') ?? '').toLowerCase();
    // un 200 con una página (aviso de "demasiadas peticiones", login...) no es una imagen
    if (tipo.startsWith('text/') || tipo.contains('json')) throw Exception('no es una imagen ($tipo)');
    final datos = (await r.arrayBuffer().toDart).toDart.asUint8List();
    if (datos.isEmpty) throw Exception('imagen vacía');
    _guardar(url, datos);
    return datos;
  } finally {
    reloj.cancel();
  }
}

void _guardar(String url, Uint8List datos) {
  if (datos.length > 8 * 1024 * 1024) return;
  _bytes[url] = datos;
  _bytesTotal += datos.length;
  while (_bytesTotal > _bytesMaximo && _bytes.isNotEmpty) {
    final primero = _bytes.keys.first;
    _bytesTotal -= _bytes.remove(primero)!.length;
  }
}
