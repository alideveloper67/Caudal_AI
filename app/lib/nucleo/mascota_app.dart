import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

import 'fondo_app.dart';
import 'mascota_hecha.dart';
import 'social.dart';
import '../ui/imagen_red.dart';

/// Una mascotita del catálogo (`assets/mascotas/catalogo.json`).
class Mascota {
  const Mascota({
    required this.clave,
    required this.nombre,
    required this.origen,
    required this.ancho,
    this.cuadros = 2,
    this.densidad = 1,
    required this.alto,
    required this.arcoiris,
    this.estela = '',
    this.estelaAncho = 11,
    this.estelaAlto = 11,
    this.soloCuentas = const [],
    this.url = '',
    this.urlGrande = '',
    this.propiaId = '',
    this.mia = false,
    this.paraTodos = false,
  });

  /// Las mascotitas propias (hechas con una imagen desde la cuenta del equipo de Caudal) viven en
  /// la nube: [url] es su hoja y [urlGrande] el personaje para el fondo. Vacías en las del catálogo.
  final String url, urlGrande;

  /// Id en la nube de una mascotita propia ('' en las del catálogo).
  final String propiaId;

  /// La creó esta cuenta (puede borrarla o compartirla).
  final bool mia;

  /// Compartida con todas las cuentas.
  final bool paraTodos;

  bool get esPropia => url.isNotEmpty;

  /// De dónde se pinta: la nube (guardada en caché) o los archivos de la app.
  ImageProvider get proveedor =>
      esPropia ? imagenDeRed(url, cacheKey: url) : AssetImage(imagen);

  /// Si no está vacía, la mascota es solo de esas cuentas (sus ids en la nube):
  /// solo ellas la ven y la pueden elegir, aunque no sean donadoras.
  final List<String> soloCuentas;

  bool get esExclusiva => soloCuentas.isNotEmpty;

  /// ¿Es de esta cuenta? (las que no son exclusivas son de todas)
  bool esDe(String cuenta) => !esExclusiva || (cuenta.isNotEmpty && soloCuentas.contains(cuenta));

  final String clave, nombre, origen;

  /// Tamaño de UN cuadro (la hoja trae [cuadros] lado a lado).
  final int ancho, alto;

  /// Cuántos cuadros de animación trae la hoja (2 o más; por defecto 2).
  final int cuadros;

  /// Píxeles de la hoja por píxel en pantalla (por defecto 1). Con 2 la hoja trae el doble de detalle:
  /// cada cuadro mide (ancho*2)x(alto*2) y se dibuja en el espacio de [ancho]x[alto].
  final int densidad;

  /// Deja una estela de arcoíris detrás (Nyan Cat).
  final bool arcoiris;

  /// Forma del detallito que va quedando atrás ('' = ninguno; Nyan usa su arcoíris).
  final String estela;
  final int estelaAncho, estelaAlto;

  bool get tieneEstela => estela.isNotEmpty && !arcoiris;

  String get imagenEstela => 'assets/mascotas/estela_$clave.png';

  String get imagen => 'assets/mascotas/$clave.png';

  static Mascota? desdeJson(Object? j) {
    if (j is! Map) return null;
    final clave = '${j['clave'] ?? ''}';
    if (clave.isEmpty) return null;
    return Mascota(
      clave: clave,
      nombre: '${j['nombre'] ?? clave}',
      origen: '${j['origen'] ?? ''}',
      ancho: (j['ancho'] as num?)?.toInt() ?? 24,
      cuadros: math.max(2, (j['cuadros'] as num?)?.toInt() ?? 2),
      densidad: math.max(1, (j['densidad'] as num?)?.toInt() ?? 1),
      alto: (j['alto'] as num?)?.toInt() ?? 22,
      arcoiris: j['arcoiris'] == true,
      estela: '${j['estela'] ?? ''}',
      estelaAncho: (j['estela_ancho'] as num?)?.toInt() ?? 11,
      estelaAlto: (j['estela_alto'] as num?)?.toInt() ?? 11,
      soloCuentas: [
        for (final x in (j['solo_cuentas'] is List ? j['solo_cuentas'] as List : [j['solo_cuenta']]))
          if (x != null && '$x'.isNotEmpty) '$x',
      ],
    );
  }

  /// Una mascotita propia tal como la devuelve `mascotas_propias_ver` ([urlDe] arma la dirección
  /// pública de una ruta del almacén). Las que no son para todos, solo las ve su dueño.
  static Mascota? desdePropia(Object? j, String Function(String ruta) urlDe) {
    if (j is! Map) return null;
    final id = '${j['id'] ?? ''}';
    final hoja = '${j['hoja'] ?? ''}';
    if (id.isEmpty || hoja.isEmpty) return null;
    final paraTodos = j['para_todos'] == true;
    final grande = '${j['grande'] ?? ''}';
    return Mascota(
      clave: 'propia_$id',
      nombre: '${j['nombre'] ?? 'Mi mascotita'}',
      origen: 'Hecha por el equipo de Caudal',
      ancho: (j['ancho'] as num?)?.toInt() ?? 48,
      alto: (j['alto'] as num?)?.toInt() ?? 50,
      cuadros: math.max(2, (j['cuadros'] as num?)?.toInt() ?? 4),
      densidad: math.max(1, (j['densidad'] as num?)?.toInt() ?? 4),
      arcoiris: false,
      soloCuentas: paraTodos ? const [] : ['${j['user_id'] ?? ''}'],
      url: urlDe(hoja),
      urlGrande: grande.isEmpty ? '' : urlDe(grande),
      propiaId: id,
      mia: j['mia'] == true,
      paraTodos: paraTodos,
    );
  }

  Map<String, Object?> get jsonPropia => {
        'id': propiaId, 'nombre': nombre, 'ancho': ancho, 'alto': alto, 'cuadros': cuadros,
        'densidad': densidad, 'para_todos': paraTodos, 'mia': mia, 'url': url, 'url_grande': urlGrande,
        'user_id': soloCuentas.isEmpty ? '' : soloCuentas.first,
      };

  /// Lo guardado en el teléfono con [jsonPropia] (las direcciones ya completas).
  static Mascota? desdeGuardada(Object? j) {
    if (j is! Map) return null;
    final url = '${j['url'] ?? ''}', grande = '${j['url_grande'] ?? ''}';
    return desdePropia({...j, 'hoja': url}, (r) => r)?._conGrande(grande);
  }

  Mascota _conGrande(String g) => Mascota(
        clave: clave, nombre: nombre, origen: origen, ancho: ancho, alto: alto, cuadros: cuadros,
        densidad: densidad, arcoiris: arcoiris, soloCuentas: soloCuentas, url: url, urlGrande: g,
        propiaId: propiaId, mia: mia, paraTodos: paraTodos,
      );
}

List<Mascota> leerCatalogoMascotas(String texto) {
  final d = jsonDecode(texto);
  if (d is! List) return const [];
  return d.map(Mascota.desdeJson).whereType<Mascota>().toList();
}

/// «Mascotita del reproductor»: un personaje que camina sobre la barra de
/// progreso. Es exclusivo de las cuentas «Donador de Caudal» y «Fundador de
/// Caudal»: el permiso es el mismo del fondo ([FondoApp.puede]) y lo decide el
/// servidor. La elección se guarda en el teléfono, por cuenta.
class MascotaApp extends ChangeNotifier {
  MascotaApp._() {
    // si el permiso cambia (entra una cuenta, deja de ser donadora...), se repinta
    FondoApp.i.addListener(notifyListeners);
  }
  static final MascotaApp i = MascotaApp._();

  /// Las del catálogo de la app (`assets/mascotas/catalogo.json`).
  List<Mascota> _deLaApp = const [];

  /// Las propias de la nube (las mías y las compartidas con todos).
  List<Mascota> propias = const [];

  /// Todas: las propias primero (lo nuevo y lo tuyo arriba) y después las del catálogo.
  List<Mascota> get catalogo => [...propias, ..._deLaApp];

  /// ¿Esta cuenta es del equipo de Caudal (la que revisa la música)? Puede crear mascotitas.
  bool soyEquipo = false;

  /// Mostrar la mascotita propia elegida también como personaje del fondo.
  bool enFondo = true;

  /// La elegida ('' = ninguna).
  String clave = '';

  String _cuenta = '';
  final _imagenes = <String, Future<ui.Image?>>{};
  final _estelas = <String, Future<ui.Image?>>{};

  bool get puede => FondoApp.i.puede;

  /// Lo que ve esta cuenta: sin las exclusivas de otras cuentas.
  List<Mascota> get disponibles => [for (final m in catalogo) if (m.esDe(_cuenta)) m];

  /// Las de siempre: donadores y fundadores. Una exclusiva: solo sus cuentas.
  bool puedeElegir(Mascota m) => m.esExclusiva ? m.esDe(_cuenta) : puede;

  /// Esta cuenta tiene alguna mascota solo suya.
  bool get tieneExclusivas => _cuenta.isNotEmpty && catalogo.any((m) => m.esExclusiva && m.esDe(_cuenta));

  Mascota? get actual {
    for (final m in disponibles) {
      if (m.clave == clave) return m;
    }
    return null;
  }

  /// Se muestra solo si hay una elegida que exista y la cuenta pueda tenerla.
  bool get activa {
    final m = actual;
    return m != null && puedeElegir(m);
  }

  Future<void> cargarCatalogo({String? texto}) async {
    if (catalogo.isNotEmpty && texto == null) return;
    try {
      _deLaApp = leerCatalogoMascotas(texto ?? await rootBundle.loadString('assets/mascotas/catalogo.json'));
      notifyListeners();
    } catch (_) {}
  }

  /// Al entrar a una cuenta: el catálogo y la elección guardada en el teléfono.
  ///
  /// Con [social] (sesión con internet), después trae de la nube las mascotitas propias y si la
  /// cuenta es del equipo de Caudal. Lo guardado en el teléfono se ve al instante; sin conexión se
  /// queda lo guardado.
  Future<void> iniciar(String cuentaId, {Social? social}) async {
    _cuenta = cuentaId;
    await cargarCatalogo();
    try {
      final p = await SharedPreferences.getInstance();
      clave = p.getString(_llave) ?? '';
      enFondo = p.getBool('${_llave}_fondo') ?? true;
      _leerPropiasGuardadas(p.getString('${_llave}_propias'));
    } catch (_) {
      clave = '';
    }
    notifyListeners();
    if (social != null) await actualizarPropias(social);
  }

  void _leerPropiasGuardadas(String? texto) {
    if (texto == null || texto.isEmpty) return;
    try {
      final d = jsonDecode(texto);
      if (d is! Map) return;
      soyEquipo = d['equipo'] == true;
      propias = [for (final x in (d['lista'] as List? ?? const [])) Mascota.desdeGuardada(x)].whereType<Mascota>().toList();
    } catch (_) {}
  }

  Future<void> _guardarPropias() async {
    if (_cuenta.isEmpty) return;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString('${_llave}_propias', jsonEncode({
        'equipo': soyEquipo,
        'lista': [for (final m in propias) m.jsonPropia],
      }));
    } catch (_) {}
  }

  /// Trae de la nube las mascotitas propias y si soy del equipo. Si el servidor aún no tiene
  /// `mascotas_propias.sql` (o no hay red), se queda lo que había.
  Future<void> actualizarPropias(Social social) async {
    final cuenta = _cuenta;
    try {
      // crear mascotitas para todos es el módulo «Mascotitas» de la moderación
      final equipo = (await social.miModeracion()).tiene(ModuloModeracion.mascotas);
      final filas = await social.sesion.rpc('mascotas_propias_ver');
      if (cuenta != _cuenta) return;
      soyEquipo = equipo;
      propias = [
        for (final f in (filas is List ? filas : const []))
          Mascota.desdePropia(f, (r) => Social.urlPublica('avatares', r)),
      ].whereType<Mascota>().toList();
      _imagenes.removeWhere((k, _) => k.startsWith('propia_') && !propias.any((m) => m.clave == k));
      notifyListeners();
      await _guardarPropias();
    } catch (_) {
      // sin conexión o sin la tabla todavía: se queda lo guardado
    }
  }

  /// Crea una mascotita con una imagen (solo el equipo de Caudal): la convierte aquí mismo, sube
  /// la hoja y el personaje grande a la carpeta de la cuenta y guarda la ficha. Queda elegida.
  Future<Mascota> crearPropia(Social social, MascotaHecha hecha, String nombre, {bool paraTodos = false}) async {
    final marca = DateTime.now().millisecondsSinceEpoch;
    final base = '${social.yo}/mascotas/$marca';
    final rutaHoja = '$base.png', rutaGrande = '${base}_grande.png';
    await social.sesion.subir('avatares', rutaHoja, hecha.hoja, 'image/png', reemplazar: true);
    await social.sesion.subir('avatares', rutaGrande, hecha.grande, 'image/png', reemplazar: true);
    final id = await social.sesion.rpc('mascota_propia_crear', {
      'p_nombre': nombre.trim().isEmpty ? 'Mi mascotita' : nombre.trim(),
      'p_hoja': rutaHoja,
      'p_grande': rutaGrande,
      'p_ancho': hecha.ancho,
      'p_alto': hecha.alto,
      'p_cuadros': hecha.cuadros,
      'p_densidad': hecha.densidad,
      'p_para_todos': paraTodos,
    });
    final m = Mascota.desdePropia({
      'id': '$id', 'user_id': social.yo, 'nombre': nombre.trim().isEmpty ? 'Mi mascotita' : nombre.trim(),
      'hoja': rutaHoja, 'grande': rutaGrande, 'ancho': hecha.ancho, 'alto': hecha.alto,
      'cuadros': hecha.cuadros, 'densidad': hecha.densidad, 'para_todos': paraTodos, 'mia': true,
    }, (r) => Social.urlPublica('avatares', r))!;
    propias = [m, ...propias];
    notifyListeners();
    await _guardarPropias();
    await elegir(m.clave);
    return m;
  }

  /// Compartir una mía con todos (la eligen donadores y fundadores) o dejarla solo para mí.
  Future<void> compartirPropia(Social social, Mascota m, bool paraTodos) async {
    if (!m.mia) return;
    await social.sesion.rpc('mascota_propia_compartir', {'p_id': m.propiaId, 'p_para_todos': paraTodos});
    await actualizarPropias(social);
  }

  /// Borrar una mía (la ficha y sus imágenes).
  Future<void> borrarPropia(Social social, Mascota m) async {
    if (!m.mia) return;
    await social.sesion.rpc('mascota_propia_borrar', {'p_id': m.propiaId});
    try {
      final rutas = [for (final u in [m.url, m.urlGrande]) if (u.contains('/public/avatares/')) u.split('/public/avatares/').last];
      if (rutas.isNotEmpty) await social.sesion.borrarArchivos('avatares', rutas);
    } catch (_) {}
    if (clave == m.clave) await elegir('');
    propias = [for (final x in propias) if (x.clave != m.clave) x];
    notifyListeners();
    await _guardarPropias();
  }

  /// Mostrarla también como personaje del fondo (o no).
  Future<void> ponerEnFondo(bool si) async {
    enFondo = si;
    notifyListeners();
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool('${_llave}_fondo', si);
    } catch (_) {}
  }

  /// La imagen grande de la mascotita propia elegida, para el personaje del fondo (null = el del tema).
  String? get personajeFondo {
    if (!enFondo || !activa) return null;
    final m = actual;
    return m != null && m.esPropia && m.urlGrande.isNotEmpty ? m.urlGrande : null;
  }

  Future<void> elegir(String nueva) async {
    if (nueva.isNotEmpty) {
      final m = catalogo.where((x) => x.clave == nueva).firstOrNull;
      if (m == null || !puedeElegir(m)) return;
    }
    clave = nueva;
    notifyListeners();
    if (_cuenta.isEmpty) return;
    try {
      final p = await SharedPreferences.getInstance();
      if (nueva.isEmpty) {
        await p.remove(_llave);
      } else {
        await p.setString(_llave, nueva);
      }
    } catch (_) {}
  }

  /// Al cerrar sesión: nada de la cuenta anterior se queda a la vista.
  void reiniciar() {
    _cuenta = '';
    clave = '';
    propias = const [];
    soyEquipo = false;
    enFondo = true;
    notifyListeners();
  }

  String get _llave => 'mascota_app_$_cuenta';

  /// La hoja de la mascota, decodificada una sola vez.
  Future<ui.Image?> imagen(String clave) {
    // una propia que aún no llegó de la nube: no se recuerda el fallo
    if (clave.startsWith('propia_') && !propias.any((m) => m.clave == clave)) return Future.value(null);
    return _imagenes.putIfAbsent(clave, () {
        final propia = propias.where((m) => m.clave == clave).firstOrNull;
        return propia != null ? _resolver(clave, propia.proveedor) : _decodificar('assets/mascotas/$clave.png');
      });
  }

  /// Una imagen de la nube (con su caché en disco), decodificada. Si falla, se puede reintentar.
  Future<ui.Image?> _resolver(String clave, ImageProvider proveedor) {
    final listo = Completer<ui.Image?>();
    final flujo = proveedor.resolve(ImageConfiguration.empty);
    late final ImageStreamListener oyente;
    oyente = ImageStreamListener((info, _) {
      if (!listo.isCompleted) listo.complete(info.image.clone());
      flujo.removeListener(oyente);
    }, onError: (_, _) {
      if (!listo.isCompleted) listo.complete(null);
      flujo.removeListener(oyente);
    });
    flujo.addListener(oyente);
    return listo.future.timeout(const Duration(seconds: 20), onTimeout: () => null).then((im) {
      // sin red: que la próxima vez lo vuelva a intentar
      if (im == null) _imagenes.remove(clave);
      return im;
    });
  }

  /// Las dos variantes de la estela (11x11 lado a lado), decodificadas una sola vez.
  Future<ui.Image?> imagenEstela(String clave) =>
      _estelas.putIfAbsent(clave, () => _decodificar('assets/mascotas/estela_$clave.png'));

  Future<ui.Image?> _decodificar(String ruta) async {
    try {
      final datos = await rootBundle.load(ruta);
      final codec = await ui.instantiateImageCodec(datos.buffer.asUint8List());
      return (await codec.getNextFrame()).image;
    } catch (_) {
      return null;
    }
  }
}


/// Cómo se pinta la hoja de una mascota: las de densidad 4 (el doble de detalle que la pantalla de un
/// teléfono) se reducen con suavizado para no perder trazos; las de siempre, píxel a píxel.
FilterQuality filtroMascota(int densidad) => densidad >= 3 ? FilterQuality.medium : FilterQuality.none;
