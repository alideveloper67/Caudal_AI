import 'historias.dart';
import 'nube.dart';
import 'perfil_social.dart' show PersonaBreve;

/// Historias destacadas (supabase/historias_destacadas.sql), beneficio de donador: colecciones con
/// nombre y portada que salen como círculos bajo el encabezado del perfil y no caducan. Cada historia
/// destacada es una copia de la historia de 24 h (canción, tramo, texto, emoji, diseño y letra) y se
/// ve con el mismo visor ([Historia.destacada] = true).
///
/// Si su dueño deja de donar, los demás dejan de verlas ([DestacadasPerfil.activas] = false) pero no se
/// borran: vuelven solas si dona de nuevo. Aquí no se dibuja nada; los modelos son tolerantes.

String _s(Object? v, [String defecto = '']) => v == null ? defecto : '$v';
int _i(Object? v, [int defecto = 0]) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? defecto;
bool _b(Object? v, [bool defecto = false]) => v is bool ? v : (v == null ? defecto : '$v' == 'true');
Map<String, dynamic>? _mapa(Object? v) => v is Map ? Map<String, dynamic>.from(v) : null;

/// Una colección destacada.
class Destacada {
  const Destacada({required this.id, required this.nombre, this.portada, this.historias = const [], this.total = 0, this.retiradas = 0});

  final int id;
  final String nombre;

  /// La historia que hace de portada (la elegida o la primera). Null si está vacía.
  final Historia? portada;
  final List<Historia> historias;
  final int total;

  /// Solo en las mías: cuántas retiró la moderación (ya no se ven).
  final int retiradas;

  bool get vacia => historias.isEmpty;

  /// ¿Ya está dentro esta historia de 24 h?
  bool tiene(int historiaOriginal) => historias.any((h) => h.original == historiaOriginal);

  static const maxNombre = 30;

  /// Una línea, sin espacios de más, 30 letras como mucho (el servidor hace lo mismo).
  static String limpiarNombre(String t) {
    final l = t.replaceAll(RegExp(r'\s+'), ' ').trim();
    return l.length <= maxNombre ? l : l.substring(0, maxNombre).trimRight();
  }

  static Destacada? desde(Object? v) {
    final m = _mapa(v);
    if (m == null || _i(m['id']) <= 0) return null;
    final historias = [
      for (final x in (m['historias'] is List ? m['historias'] as List : const []))
        ?Historia.desde(x),
    ];
    return Destacada(
      id: _i(m['id']),
      nombre: _s(m['nombre']).trim().isEmpty ? 'Destacada' : _s(m['nombre']).trim(),
      portada: Historia.desde(m['portada']) ?? (historias.isEmpty ? null : historias.first),
      historias: historias,
      total: _i(m['total'], historias.length),
      retiradas: _i(m['retiradas']),
    );
  }

  /// Las historias de la colección como un grupo para el visor (con su nombre en lugar de «Tu historia»).
  GrupoHistorias grupo(PersonaBreve dueno, {bool esMio = false}) =>
      GrupoHistorias(persona: dueno, esMio: esMio, historias: historias, titulo: nombre, clave: id);
}

/// Las destacadas de un perfil, como las ve quien pregunta.
class DestacadasPerfil {
  const DestacadasPerfil({
    required this.persona,
    this.esMio = false,
    this.activas = true,
    this.colecciones = const [],
    this.maximo = 10,
    this.maximoHistorias = 50,
    this.creada,
  });

  final PersonaBreve persona;
  final bool esMio;

  /// ¿Tiene beneficios de donador? Si no, los demás no ven nada y su dueño las ve ocultas.
  final bool activas;
  final List<Destacada> colecciones;
  final int maximo;
  final int maximoHistorias;

  /// Tras crear una: su id.
  final int? creada;

  bool get vacia => colecciones.isEmpty;
  bool get puedeCrear => esMio && activas && colecciones.length < maximo;

  /// Las que se enseñan en el perfil (las vacías solo a su dueño).
  List<Destacada> get visibles => [for (final c in colecciones) if (esMio || !c.vacia) c];

  static DestacadasPerfil? desde(Object? v) {
    final m = _mapa(v);
    final p = PersonaBreve.desde(m);
    if (m == null || p == null) return null;
    return DestacadasPerfil(
      persona: p,
      esMio: _b(m['es_mio']),
      activas: _b(m['activas'], true),
      maximo: _i(m['maximo'], 10).clamp(1, 100),
      maximoHistorias: _i(m['maximo_historias'], 50).clamp(1, 500),
      creada: m['creada'] == null ? null : _i(m['creada']),
      colecciones: [
        for (final x in (m['colecciones'] is List ? m['colecciones'] as List : const []))
          ?Destacada.desde(x),
      ],
    );
  }

  /// Los grupos para el visor, en el orden del perfil (las vacías se saltan).
  List<GrupoHistorias> grupos() => [for (final c in visibles) if (!c.vacia) c.grupo(persona, esMio: esMio)];
}

/// Llama a las funciones de supabase/historias_destacadas.sql. Las lecturas devuelven null si el
/// servidor aún no tiene el archivo (el perfil sigue como siempre); los cambios lanzan con un mensaje
/// legible si no se pueden hacer.
class DestacadasApi {
  DestacadasApi(this._llamar);
  factory DestacadasApi.de(Sesion sesion) => DestacadasApi(sesion.rpc);

  final Future<dynamic> Function(String nombre, Map<String, dynamic> parametros) _llamar;

  static String _u(String usuario) => usuario.trim().replaceFirst('@', '').toLowerCase();

  Future<DestacadasPerfil?> de(String usuario) async {
    try {
      return DestacadasPerfil.desde(await _llamar('destacadas_de', {'p_usuario': _u(usuario)}));
    } on SinConexion {
      rethrow;
    } on ErrorNube {
      return null;
    }
  }

  Future<DestacadasPerfil?> _cambiar(String nombre, Map<String, dynamic> p) async =>
      DestacadasPerfil.desde(await _llamar(nombre, p));

  Future<DestacadasPerfil?> crear(String nombre, {int? historia}) => _cambiar('destacadas_crear', {
        'p_nombre': Destacada.limpiarNombre(nombre),
        'p_historia': historia,
      });

  Future<DestacadasPerfil?> renombrar(int id, String nombre) =>
      _cambiar('destacadas_renombrar', {'p_id': id, 'p_nombre': Destacada.limpiarNombre(nombre)});

  /// [item] = id de la historia destacada (null = la primera).
  Future<DestacadasPerfil?> portada(int id, int? item) => _cambiar('destacadas_portada', {'p_id': id, 'p_item': item});

  Future<DestacadasPerfil?> borrar(int id) => _cambiar('destacadas_borrar', {'p_id': id});

  /// [historia] = id de una historia mía de 24 h.
  Future<DestacadasPerfil?> anadir(int id, int historia) => _cambiar('destacadas_anadir', {'p_id': id, 'p_historia': historia});

  /// [item] = id de la historia destacada.
  Future<DestacadasPerfil?> quitar(int id, int item) => _cambiar('destacadas_quitar', {'p_id': id, 'p_item': item});

  Future<bool> reportar(int item, [String motivo = '']) async =>
      await _llamar('destacadas_reportar', {'p_item': item, 'p_motivo': motivo.trim()}) == true;
}
