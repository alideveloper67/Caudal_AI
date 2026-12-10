import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/painting.dart';

/// Fuera de la web no se usa (imagen_red.dart va por CachedNetworkImageProvider, como siempre).
ImageProvider proveedorWeb(String url) => CachedNetworkImageProvider(url);
