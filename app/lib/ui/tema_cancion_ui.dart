// «Tema que cambia con la canción» (donadores): conecta la opción (nucleo/tema_cancion.dart) con el
// reproductor y con los colores de la app (C en tema.dart).
//
// La paleta sale del extractor de siempre (reproductor/paleta_portada.dart): la carátula se lee ya
// reducida a 32 px y cada URL se calcula una sola vez (queda en su caché). Al cambiar de canción solo
// cambian los colores; la app (main.dart) se repinta con el tema nuevo y el MaterialApp lo funde en
// unos 600 ms. Al apagar la opción, perder los beneficios o quedarse sin canción, vuelve el tema de siempre.

import 'package:flutter/material.dart';

import '../nucleo/coleccion.dart' show Json;
import '../nucleo/fondo_app.dart';
import '../nucleo/premium.dart';
import '../nucleo/premium_letras.dart';
import '../nucleo/tema_cancion.dart';
import '../reproduccion/reproductor.dart';
import 'paginas/donar.dart' show mostrarDonar;
import 'reproductor/paleta_portada.dart';
import 'tema.dart';

/// Lo que se pinta: una sola instancia para toda la app.
class TemaCancionApp {
  TemaCancionApp._();
  static final TemaCancionApp i = TemaCancionApp._();

  /// De dónde sale la paleta de una carátula (las pruebas ponen una fija).
  Future<PaletaPortada> Function(String url) paletaDeUrl = paletaDe;

  ChangeNotifier? _r;
  Json? Function()? _actual;
  bool _enganchado = false;
  bool _activoAntes = false;
  String _url = '';

  /// El tema de siempre (acento, alto, texto encima) mientras manda el de la canción.
  (Color, Color, Color)? _base;

  /// Empieza a seguir lo que suena en [r].
  void vincular(Reproductor r) => vincularCon(r, () => r.actual);

  /// Igual que [vincular] con cualquier cosa que avise al cambiar de canción (para las pruebas).
  void vincularCon(ChangeNotifier r, Json? Function() actual) {
    if (!_enganchado) {
      _enganchado = true;
      TemaCancion.i.addListener(_revisar);
      Premium.i.addListener(_revisarBeneficios);
      FondoApp.i.addListener(_revisarBeneficios);
      Aspecto.alAplicar = _trasAplicarAspecto;
      TemaCancion.i.cargar();
    }
    if (identical(r, _r)) return;
    _r?.removeListener(_mirar);
    _r = r..addListener(_mirar);
    _actual = actual;
    _url = '';
    _activoAntes = TemaCancion.i.activo;
    _mirar();
  }

  /// Al cerrar la sesión: deja de seguir al reproductor y vuelve el tema de siempre.
  void desvincular() {
    _r?.removeListener(_mirar);
    _r = null;
    _actual = null;
    _url = '';
    _poner(null);
  }

  String _urlActual() {
    final a = _actual?.call();
    return a == null ? '' : '${a['miniatura'] ?? ''}';
  }

  void _mirar() {
    final url = _urlActual();
    if (url == _url) return;
    _url = url;
    _pedir();
  }

  void _revisarBeneficios() => TemaCancion.i.revisar();

  /// La opción o los beneficios cambiaron: se enciende o se apaga.
  void _revisar() {
    final activo = TemaCancion.i.activo;
    if (activo == _activoAntes) return;
    _activoAntes = activo;
    _pedir();
  }

  Future<void> _pedir() async {
    final url = _url;
    if (!TemaCancion.i.activo || url.isEmpty) {
      _poner(null);
      return;
    }
    final hecha = paletaEnCache(url);
    final PaletaPortada p;
    try {
      p = hecha ?? await paletaDeUrl(url);
    } catch (_) {
      return;
    }
    // mientras se calculaba pudo cambiar la canción o apagarse la opción
    if (url != _url || !TemaCancion.i.activo) return;
    if (p == PaletaPortada.neutra) {
      _poner(null);
      return;
    }
    _poner(coloresDeCancion(acento: p.acento, fondo: p.fondo, contraste: p.contraste, fondoApp: C.fondo));
  }

  void _poner(ColoresCancion? c) {
    if (c == null) {
      final b = _base;
      if (b != null) {
        C.acento = b.$1;
        C.acentoAlto = b.$2;
        C.acentoTexto = b.$3;
        _base = null;
      }
    } else {
      _base ??= (C.acento, C.acentoAlto, C.acentoTexto);
      _ponerEnC(c);
    }
    TemaCancion.i.colores = c;
  }

  void _ponerEnC(ColoresCancion c) {
    C.acento = c.acento;
    C.acentoAlto = c.acentoAlto;
    C.acentoTexto = c.acentoTexto;
  }

  /// Aspecto.aplicar acaba de poner el tema elegido: ese pasa a ser el «de siempre» y la canción sigue mandando.
  void _trasAplicarAspecto() {
    final c = TemaCancion.i.colores;
    if (c == null) return;
    _base = (C.acento, C.acentoAlto, C.acentoTexto);
    _ponerEnC(c);
  }

  /// El tema de siempre, ahora (para las pruebas).
  (Color, Color, Color)? get baseParaPruebas => _base;

  /// Solo para pruebas.
  void reiniciarParaPruebas() {
    desvincular();
    if (_enganchado) {
      TemaCancion.i.removeListener(_revisar);
      Premium.i.removeListener(_revisarBeneficios);
      FondoApp.i.removeListener(_revisarBeneficios);
      Aspecto.alAplicar = null;
    }
    _enganchado = false;
    _activoAntes = false;
    paletaDeUrl = paletaDe;
  }
}

/// La opción en Ajustes › Aspecto. Quien no es donador la ve con un candado que lleva a donar.
class AjusteTemaCancion extends StatelessWidget {
  const AjusteTemaCancion({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([TemaCancion.i, Premium.i, FondoApp.i]),
        builder: (context, _) {
          final puede = esPremiumLetras();
          final c = TemaCancion.i.colores;
          return SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: AnimatedContainer(
              duration: const Duration(milliseconds: 600),
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: SweepGradient(colors: c == null
                    ? [C.acento, C.violeta, C.acento]
                    : [c.acento, c.contraste, c.fondo, c.acento]),
              ),
              child: puede ? null : const Icon(Icons.lock_outline_rounded, size: 16, color: Colors.white),
            ),
            title: const Text('Colores que cambian con la canción'),
            subtitle: Text(
                puede
                    ? 'El color de la app, el Inicio y el reproductor toman los tonos de la carátula que suena. '
                        'Al apagarlo vuelve tu color.'
                    : 'Los colores de la app siguen a la carátula que suena. Exclusivo para donadores.',
                style: estiloSecundario),
            value: puede && TemaCancion.i.encendido,
            onChanged: (v) {
              if (!puede) {
                mostrarDonar(context);
                return;
              }
              TemaCancion.i.poner(v);
            },
          );
        },
      );
}
