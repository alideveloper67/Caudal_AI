import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'imagen_red_io.dart' if (dart.library.js_interop) 'imagen_red_web.dart' as plataforma;

/// Una imagen de internet como [ImageProvider].
///
/// En el teléfono y la PC es exactamente el CachedNetworkImageProvider de siempre.
/// En la web prueba alternativas si la original no sale (imagen_red_web.dart).
ImageProvider imagenDeRed(String url, {String? cacheKey}) =>
    kIsWeb ? plataforma.proveedorWeb(url) : CachedNetworkImageProvider(url, cacheKey: cacheKey);

/// La versión web de CachedNetworkImage (solo se usa con kIsWeb): misma forma de
/// uso, con el relleno mientras carga y si al final no hay imagen.
class ImagenRedWeb extends StatelessWidget {
  const ImagenRedWeb({super.key, required this.url, this.fit, this.width, this.height,
      this.alignment = Alignment.center, this.anchoCache, this.color, this.colorBlendMode,
      this.filterQuality = FilterQuality.medium, this.fundido = const Duration(milliseconds: 160),
      this.cargando, this.fallo});

  final String url;
  final BoxFit? fit;
  final double? width;
  final double? height;
  final Alignment alignment;
  final int? anchoCache;
  final Color? color;
  final BlendMode? colorBlendMode;
  final FilterQuality filterQuality;
  final Duration fundido;
  final WidgetBuilder? cargando;
  final WidgetBuilder? fallo;

  @override
  Widget build(BuildContext context) => Image(
        image: ResizeImage.resizeIfNeeded(anchoCache, null, imagenDeRed(url)),
        fit: fit,
        width: width,
        height: height,
        alignment: alignment,
        color: color,
        colorBlendMode: colorBlendMode,
        filterQuality: filterQuality,
        gaplessPlayback: true,
        frameBuilder: (context, child, frame, sincrono) {
          if (sincrono) return child;
          final relleno = cargando?.call(context) ?? const SizedBox.shrink();
          return Stack(fit: StackFit.passthrough, children: [
            if (frame == null) relleno,
            AnimatedOpacity(opacity: frame == null ? 0 : 1, duration: fundido, child: child),
          ]);
        },
        errorBuilder: (context, _, _) => fallo?.call(context) ?? cargando?.call(context) ?? const SizedBox.shrink(),
      );
}
