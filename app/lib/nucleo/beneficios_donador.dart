import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'gif_perfil.dart';
import 'nube.dart';
import 'social.dart';

// Beneficios de donador (supabase/donadores_beneficios.sql): el número de donador, el fondo animado del
// perfil y la fuente del nombre y de las notas. Aquí solo datos y servidor, sin widgets: las listas
// cerradas (las mismas claves que acepta la base), la caché en lote de las insignias y fuentes de los
// demás y lo propio de la cuenta (lo elegido, guardar y subir el GIF del fondo).
//
// El servidor manda: valida que quien guarda sea donador, descarta lo que no está en las listas y no
// entrega nada de quien ya no tiene beneficios vigentes. Si la base aún no tiene el archivo aplicado,
// todo esto simplemente no aparece: nada se rompe.

/// Una tipografía para el nombre y las notas. [familia] null = la de la app. [archivo] es el .ttf de
/// assets/fuentes_extra (se carga al usarla); sin archivo, ya viene declarada en el pubspec.
class FuenteDonadorDef {
  const FuenteDonadorDef(this.clave, this.nombre, this.familia, {this.archivo, this.tamano = 1.0, this.alto = 1.0, this.espacio});
  final String clave, nombre;
  final String? familia, archivo;

  /// Cuánto se agranda o achica para que todas se vean de un tamaño parecido.
  final double tamano;

  /// Cuánto se multiplica el alto de línea (las manuscritas necesitan más aire).
  final double alto;
  final double? espacio;
}

class BeneficiosDonador {
  BeneficiosDonador._();

  // ------------------------------------------------------------ fondos animados
  static const sinFondo = 'ninguno';
  static const fondoPropio = 'propio';

  /// Las claves que acepta la base (en el mismo orden que `fondos_animados_validos()`).
  static const fondos = ['ninguno', 'aurora', 'particulas', 'ondas', 'estrellas', 'notas', 'prisma', 'propio'];

  /// Los fondos que dibuja la app (sin «ninguno» ni «propio»).
  static const fondosDeLaApp = ['aurora', 'particulas', 'ondas', 'estrellas', 'notas', 'prisma'];

  static const nombresFondo = {
    'ninguno': 'Sin fondo',
    'aurora': 'Aurora',
    'particulas': 'Polvo de luz',
    'ondas': 'Ondas',
    'estrellas': 'Cielo estrellado',
    'notas': 'Lluvia de notas',
    'prisma': 'Prisma',
    'propio': 'Tu GIF',
  };

  static String fondo(Object? v) {
    final t = '${v ?? ''}'.trim().toLowerCase();
    return fondos.contains(t) ? t : sinFondo;
  }

  // ------------------------------------------------------------ fuentes
  static const fuentePorDefecto = 'predeterminada';

  /// Todas con licencia libre SIL Open Font License (assets/fuentes/OFL.txt y assets/fuentes_extra/LICENCIAS.txt).
  static const fuentes = [
    FuenteDonadorDef('predeterminada', 'La de Caudal', null),
    FuenteDonadorDef('pacifico', 'Pacifico', 'Pacifico', tamano: 0.94, alto: 1.12),
    FuenteDonadorDef('lobster', 'Lobster', 'Lobster', alto: 1.06),
    FuenteDonadorDef('vibes', 'Great Vibes', 'GreatVibes', archivo: 'GreatVibes-Regular.ttf', tamano: 1.22, alto: 1.06),
    FuenteDonadorDef('kaushan', 'Kaushan Script', 'KaushanScript', archivo: 'KaushanScript-Regular.ttf', tamano: 1.04, alto: 1.12),
    FuenteDonadorDef('courgette', 'Courgette', 'Courgette', archivo: 'Courgette-Regular.ttf', alto: 1.12),
    FuenteDonadorDef('abril', 'Abril Fatface', 'AbrilFatface', archivo: 'AbrilFatface-Regular.ttf', alto: 1.04),
    FuenteDonadorDef('serif', 'DM Serif', 'DMSerifDisplay'),
    FuenteDonadorDef('righteous', 'Righteous', 'Righteous'),
    FuenteDonadorDef('audiowide', 'Audiowide', 'Audiowide', archivo: 'Audiowide-Regular.ttf', tamano: 0.88, alto: 1.04),
    FuenteDonadorDef('monoton', 'Monoton', 'Monoton', archivo: 'Monoton-Regular.ttf', tamano: 0.84, alto: 1.12, espacio: 0.5),
    FuenteDonadorDef('shrikhand', 'Shrikhand', 'Shrikhand', archivo: 'Shrikhand-Regular.ttf', tamano: 0.92, alto: 1.06),
    FuenteDonadorDef('pixel', 'Pixel', 'PressStart2P', archivo: 'PressStart2P-Regular.ttf', tamano: 0.62, alto: 1.35),
  ];

  static List<String> get clavesFuente => [for (final f in fuentes) f.clave];

  static String fuente(Object? v) {
    final t = '${v ?? ''}'.trim().toLowerCase();
    return fuentes.any((f) => f.clave == t) ? t : fuentePorDefecto;
  }

  static FuenteDonadorDef defFuente(String? clave) =>
      fuentes.firstWhere((f) => f.clave == clave, orElse: () => fuentes.first);

  // ------------------------------------------------------------ insignia

  /// Lo que dice la insignia: «Fundador», «Donador #12» o «Donador» (si aún no se sabe el número).
  static String etiquetaInsignia(String tipo, int? numero) =>
      tipo == 'fundador' ? 'Fundador' : (numero != null && numero > 0 ? 'Donador #$numero' : 'Donador');

  /// Lo que se lee en voz alta.
  static String etiquetaAccesible(String tipo, int? numero) => tipo == 'fundador'
      ? 'Fundador de Caudal'
      : (numero != null && numero > 0 ? 'Donador número $numero de Caudal' : 'Donador de Caudal');

  // ------------------------------------------------------------ el GIF del fondo

  /// Lo más largo que puede durar el GIF propio (con un poco de margen sobre los 6 s).
  static const duracionMaxima = Duration(milliseconds: 6500);

  static const gifLargo = 'Ese GIF dura más de 6 segundos. Elige uno más corto.';
  static const gifSinPermiso = 'El fondo animado propio es para donadores de Caudal.';

  /// Cuánto dura un GIF sumando la espera de cada cuadro (sin decodificarlo). Null si no es un GIF.
  /// Los cuadros sin espera cuentan como 0,1 s (así los muestran los navegadores).
  static Duration? duracionGif(Uint8List b) {
    if (b.length < 13 || !GifPerfil.esGif(b)) return null;
    var cs = 0;
    for (var i = 0; i + 7 < b.length; i++) {
      // extensión de control de gráficos: 0x21 0xF9 0x04 <banderas> <espera lo> <espera hi> <transparente> 0x00
      if (b[i] == 0x21 && b[i + 1] == 0xF9 && b[i + 2] == 0x04 && b[i + 7] == 0x00) {
        final d = b[i + 4] | (b[i + 5] << 8);
        cs += d <= 1 ? 10 : d;
        i += 7;
      }
    }
    return Duration(milliseconds: cs * 10);
  }

  /// Deja el GIF listo para subir (recortado y reducido como el fondo del perfil) o lanza un [ErrorNube]
  /// con un mensaje claro: que no es un GIF, que dura más de 6 s o que pesa demasiado.
  static Future<Uint8List> prepararGif(Uint8List bytes) async {
    final d = duracionGif(bytes);
    if (d == null) throw const ErrorNube(GifPerfil.ilegible);
    if (d > duracionMaxima) throw const ErrorNube(gifLargo);
    return GifPerfil.preparar(bytes, foto: false);
  }
}

// =============================================================== insignias y fuentes de los demás

/// Lo que se ve de alguien: su insignia (si es donador o fundador vigente) y su fuente.
@immutable
class DistintivoDonador {
  const DistintivoDonador({this.tipo, this.numero, this.fuente = BeneficiosDonador.fuentePorDefecto, this.usuario = '', this.id = ''});

  /// 'donador', 'fundador' o null (sin insignia, p. ej. con el pase de prueba).
  final String? tipo;
  final int? numero;
  final String fuente;
  final String usuario, id;

  bool get tieneInsignia => tipo == 'donador' || tipo == 'fundador';
  bool get fundador => tipo == 'fundador';
  String get etiqueta => BeneficiosDonador.etiquetaInsignia(tipo ?? '', numero);

  static DistintivoDonador? desde(Object? v) {
    if (v is! Map) return null;
    final t = '${v['tipo'] ?? ''}'.trim().toLowerCase();
    final n = v['numero'];
    return DistintivoDonador(
      tipo: t == 'donador' || t == 'fundador' ? t : null,
      numero: n is num ? n.toInt() : int.tryParse('${n ?? ''}'),
      fuente: BeneficiosDonador.fuente(v['fuente']),
      usuario: '${v['usuario'] ?? ''}'.trim().toLowerCase(),
      id: '${v['id'] ?? ''}'.trim(),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is DistintivoDonador &&
      other.tipo == tipo &&
      other.numero == numero &&
      other.fuente == fuente &&
      other.usuario == usuario &&
      other.id == id;

  @override
  int get hashCode => Object.hash(tipo, numero, fuente, usuario, id);
}

/// Las insignias y fuentes de los demás, pedidas solas y en lote (como [ColoresNombre]): cada nombre o
/// nota en pantalla apunta su usuario (o su id) y a los ~60 ms sale UNA sola pregunta al servidor
/// (`distintivos_donador`). Se recuerda también quién no tiene nada, para no volver a preguntar.
class DistintivosDonador extends ChangeNotifier {
  DistintivosDonador._();
  static final DistintivosDonador i = DistintivosDonador._();

  @visibleForTesting
  static Duration espera = const Duration(milliseconds: 60);

  static const porLote = 200;

  /// Para las pruebas: en vez de llamar al servidor, esta función recibe el lote.
  @visibleForTesting
  static Future<dynamic> Function(List<String> usuarios, List<String> ids)? llamadaPrueba;

  final Map<String, DistintivoDonador?> _porUsuario = {};
  final Map<String, DistintivoDonador?> _porId = {};
  final Set<String> _usuarios = {}, _ids = {};
  Timer? _reloj;
  Social? _social;

  static String _norm(String u) => u.trim().replaceFirst('@', '').toLowerCase();
  static final _uuid = RegExp(r'^[0-9a-fA-F-]{36}$');

  /// Lo sabido de [usuario] (null si no tiene nada o si aún no se sabe).
  DistintivoDonador? de(String usuario) => _porUsuario[_norm(usuario)];
  DistintivoDonador? deId(String id) => _porId[id.trim()];

  /// Apunta [usuario] para preguntar. Sin sesión (y fuera de las pruebas) no hace nada.
  void pedir(Social? social, String usuario) {
    final u = _norm(usuario);
    if (u.isEmpty || _porUsuario.containsKey(u) || _usuarios.contains(u)) return;
    if (!_listo(social)) return;
    _usuarios.add(u);
    _reloj ??= Timer(espera, () => unawaited(_lanzar()));
  }

  /// Igual que [pedir], por id de cuenta (las notas a veces solo traen el id).
  void pedirId(Social? social, String id) {
    final x = id.trim();
    if (!_uuid.hasMatch(x) || _porId.containsKey(x) || _ids.contains(x)) return;
    if (!_listo(social)) return;
    _ids.add(x);
    _reloj ??= Timer(espera, () => unawaited(_lanzar()));
  }

  bool _listo(Social? social) {
    if (social == null && llamadaPrueba == null) return false;
    if (social != null) _social = social;
    return true;
  }

  Future<void> _lanzar() async {
    _reloj = null;
    final us = _usuarios.take(porLote).toList();
    final ids = _ids.take(porLote).toList();
    _usuarios.removeAll(us);
    _ids.removeAll(ids);
    if (_usuarios.isNotEmpty || _ids.isNotEmpty) _reloj = Timer(espera, () => unawaited(_lanzar()));
    if (us.isEmpty && ids.isEmpty) return;
    try {
      final r = llamadaPrueba != null
          ? await llamadaPrueba!(us, ids)
          : await _social!.sesion.rpc('distintivos_donador', {'p_usuarios': us, 'p_ids': ids});
      final lista = leer(r);
      for (final u in us) {
        _porUsuario[u] = null;
      }
      for (final x in ids) {
        _porId[x] = null;
      }
      for (final d in lista) {
        if (d.usuario.isNotEmpty) _porUsuario[d.usuario] = d;
        if (d.id.isNotEmpty) _porId[d.id] = d;
      }
      notifyListeners();
    } on SinConexion {
      // sin internet: se vuelve a preguntar la próxima vez que se vean
    } catch (_) {
      // la base aún no tiene la función: sin insignias, sin volver a preguntar
      for (final u in us) {
        _porUsuario[u] = null;
      }
      for (final x in ids) {
        _porId[x] = null;
      }
    }
  }

  /// La respuesta del servidor ya limpia.
  static List<DistintivoDonador> leer(Object? v) {
    if (v is! List) return const [];
    return [
      for (final x in v)
        if (DistintivoDonador.desde(x) case final d? when d.usuario.isNotEmpty || d.id.isNotEmpty) d,
    ];
  }

  /// Para las pruebas y vistas previas: deja sabido lo de [usuario] sin preguntar.
  @visibleForTesting
  void poner(String usuario, DistintivoDonador? d) {
    _porUsuario[_norm(usuario)] = d;
    notifyListeners();
  }

  void reiniciar() {
    _reloj?.cancel();
    _reloj = null;
    _usuarios.clear();
    _ids.clear();
    _porUsuario.clear();
    _porId.clear();
    _social = null;
    notifyListeners();
  }
}

// =============================================================== fondo del perfil de alguien

/// El fondo animado de un perfil (`fondo_perfil_donador`).
@immutable
class FondoPerfil {
  const FondoPerfil({required this.fondo, this.url = '', this.cambio});
  final String fondo;

  /// Ruta del GIF propio en el almacén (vacía si es un fondo de la app).
  final String url;
  final DateTime? cambio;

  bool get propio => fondo == BeneficiosDonador.fondoPropio;

  /// La dirección del GIF (con la marca del cambio para saltar la caché).
  String get urlCompleta =>
      url.isEmpty ? '' : Social.urlBanner(url, marca: cambio?.millisecondsSinceEpoch ?? 0);

  static FondoPerfil? desde(Object? v) {
    final m = v is List && v.isNotEmpty ? v.first : v;
    if (m is! Map) return null;
    final f = BeneficiosDonador.fondo(m['fondo']);
    if (f == BeneficiosDonador.sinFondo) return null;
    final url = '${m['url'] ?? ''}'.trim();
    if (f == BeneficiosDonador.fondoPropio && url.isEmpty) return null;
    return FondoPerfil(
      fondo: f,
      url: f == BeneficiosDonador.fondoPropio ? url : '',
      cambio: m['cambio'] == null ? null : DateTime.tryParse('${m['cambio']}'),
    );
  }

  /// El fondo del perfil de [usuario] (null si no tiene, si no se puede ver o si algo falla).
  static Future<FondoPerfil?> cargar(Social social, String usuario) async {
    try {
      return desde(await social.sesion.rpc('fondo_perfil_donador', {'p_usuario': usuario.trim().toLowerCase()}));
    } catch (_) {
      return null;
    }
  }

  /// Reporta el GIF propio de [usuario]. Devuelve el mensaje del servidor.
  static Future<String> reportar(Social social, String usuario, String motivo) async {
    try {
      final r = await social.sesion.rpc('reportar_fondo_perfil', {'p_usuario': usuario.trim().toLowerCase(), 'p_motivo': motivo});
      return r is String && r.trim().isNotEmpty ? r.trim() : 'Gracias por avisar. Lo revisaremos.';
    } on SinConexion {
      return 'Sin internet: no se pudo enviar el reporte. Inténtalo otra vez.';
    } on ErrorNube catch (e) {
      return e.mensaje;
    }
  }
}

// =============================================================== lo mío

/// Lo que eligió la cuenta (tal cual está guardado, aunque ahora no tenga beneficios) y su número.
/// Una sola instancia ([MisBeneficiosDonador.i]); al cambiar repinta lo que escucha.
class MisBeneficiosDonador extends ChangeNotifier {
  MisBeneficiosDonador._();
  static final MisBeneficiosDonador i = MisBeneficiosDonador._();

  /// 'donador', 'fundador', 'prueba' o null.
  String? tipo;

  /// El número reservado (se conserva aunque deje de donar).
  int? numero;
  String fondo = BeneficiosDonador.sinFondo;
  String url = '';
  DateTime? cambio;
  String fuente = BeneficiosDonador.fuentePorDefecto;

  /// ¿Su GIF propio está oculto por reportes? (hasta que lo revise el equipo)
  bool oculto = false;

  String _cuenta = '';

  /// Su insignia tal como la verían los demás (sin beneficios de donador vigentes, ninguna).
  DistintivoDonador get distintivo => DistintivoDonador(
        tipo: tipo == 'donador' || tipo == 'fundador' ? tipo : null,
        numero: numero,
        fuente: fuente,
      );

  FondoPerfil? get fondoPerfil => fondo == BeneficiosDonador.sinFondo
      ? null
      : fondo == BeneficiosDonador.fondoPropio
          ? (url.isEmpty ? null : FondoPerfil(fondo: fondo, url: url, cambio: cambio))
          : FondoPerfil(fondo: fondo);

  void leer(Object? v) {
    final m = v is List && v.isNotEmpty ? v.first : v;
    if (m is! Map) return;
    final t = '${m['tipo'] ?? ''}'.trim().toLowerCase();
    tipo = t.isEmpty ? null : t;
    final n = m['numero'];
    numero = n is num ? n.toInt() : int.tryParse('${n ?? ''}');
    fondo = BeneficiosDonador.fondo(m['fondo']);
    url = '${m['url'] ?? ''}'.trim();
    cambio = m['cambio'] == null ? null : DateTime.tryParse('${m['cambio']}');
    fuente = BeneficiosDonador.fuente(m['fuente']);
    oculto = m['oculto'] == true;
  }

  Map<String, Object?> _aJson() => {
        'tipo': tipo, 'numero': numero, 'fondo': fondo, 'url': url,
        'cambio': cambio?.toUtc().toIso8601String(), 'fuente': fuente, 'oculto': oculto,
      };

  /// Primero lo guardado en el teléfono (instantáneo) y después lo de la nube.
  Future<void> cargar(String cuentaId, Social? social) async {
    if (cuentaId != _cuenta) {
      _cuenta = cuentaId;
      await _leerLocal();
    }
    if (social == null) return;
    try {
      final r = await social.sesion.rpc('mis_beneficios_donador');
      if (r == null) return;
      leer(r);
      await _guardarLocal();
      notifyListeners();
    } catch (_) {
      // sin internet o sin la función en la base: se queda lo del teléfono
    }
  }

  Future<void> guardarFondo(Social social, String clave) =>
      _guardar(social, {'fondo_animado': BeneficiosDonador.fondo(clave)}, () => fondo = BeneficiosDonador.fondo(clave));

  Future<void> guardarFuente(Social social, String clave) =>
      _guardar(social, {'fuente_perfil': BeneficiosDonador.fuente(clave)}, () => fuente = BeneficiosDonador.fuente(clave));

  /// Sube el GIF (ya preparado con [BeneficiosDonador.prepararGif]) y lo deja como fondo.
  Future<void> subirFondoPropio(Social social, Uint8List gif) async {
    final ruta = '${social.yo}/fondo_animado.gif';
    try {
      await social.sesion.subir('avatares', ruta, gif, 'image/gif', reemplazar: true);
    } on SinConexion {
      throw const ErrorNube('Sin internet: no se pudo subir tu GIF. Inténtalo otra vez.');
    } on ErrorNube {
      throw const ErrorNube('No se pudo subir tu GIF. Revisa que sigas siendo donador e inténtalo otra vez.');
    }
    final ahora = DateTime.now();
    await _guardar(social, {
      'fondo_animado': BeneficiosDonador.fondoPropio,
      'fondo_animado_url': ruta,
      'fondo_animado_cambio': ahora.toUtc().toIso8601String(),
    }, () {
      fondo = BeneficiosDonador.fondoPropio;
      url = ruta;
      cambio = ahora;
    });
  }

  Future<void> _guardar(Social social, Map<String, Object?> cuerpo, void Function() poner) async {
    final antes = _aJson();
    poner();
    notifyListeners();
    try {
      await social.sesion.pedir('PATCH', 'perfiles?id=eq.${social.yo}', cuerpo: cuerpo);
      await _guardarLocal();
    } catch (e) {
      leer(antes);
      notifyListeners();
      if (e is SinConexion) throw const ErrorNube('Sin internet: no se pudo guardar. Inténtalo otra vez.');
      if (e is ErrorNube && e.mensaje.contains('respondió un error (4')) {
        throw const ErrorNube('Esto todavía no está disponible en tu cuenta. Prueba más tarde.');
      }
      if (e is ErrorNube) rethrow;
      throw const ErrorNube('No se pudo guardar. Revisa tu internet e inténtalo otra vez.');
    }
  }

  String get _clave => 'beneficios_donador_$_cuenta';

  Future<void> _leerLocal() async {
    try {
      final p = await SharedPreferences.getInstance();
      final t = p.getString(_clave);
      if (t == null) return;
      leer(jsonDecode(t));
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _guardarLocal() async {
    if (_cuenta.isEmpty) return;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_clave, jsonEncode(_aJson()));
    } catch (_) {}
  }

  void reiniciar() {
    _cuenta = '';
    tipo = null;
    numero = null;
    fondo = BeneficiosDonador.sinFondo;
    url = '';
    cambio = null;
    fuente = BeneficiosDonador.fuentePorDefecto;
    oculto = false;
    notifyListeners();
  }
}
