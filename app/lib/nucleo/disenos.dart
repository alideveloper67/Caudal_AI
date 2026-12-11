/// Los diseños de las historias y de las notas musicales: claves (las mismas que el servidor en
/// supabase/disenos_historias_notas.sql y que el escritorio en descargador/historias.py) y los
/// nombres que se enseñan. Un solo sitio para la app y las pruebas.
///
/// Una clave que no se conoce (de una app más nueva, o un dato raro) cae al diseño de siempre:
/// «portada» en las historias y «clasica» en las notas.
///
/// Los [DisenosHistoria.exclusivos] y [DisenosNota.exclusivos] son de donadores (supabase/disenos_donador.sql):
/// se ven siempre (lo publicado no cambia aunque el autor deje de donar), pero solo los publica quien
/// tiene beneficios; el servidor da su pariente de siempre ([DisenosHistoria.respaldo]) a quien no.
class DisenoDef {
  const DisenoDef(this.clave, this.nombre, this.nuevo);
  final String clave;
  final String nombre;

  /// De los que llegaron con los diseños nuevos (se enseñan primero en el selector).
  final bool nuevo;
}

class DisenosHistoria {
  DisenosHistoria._();

  static const porDefecto = 'portada';

  /// En el orden del servidor (historia_estilos).
  static const todos = [
    DisenoDef('portada', 'Carátula', false),
    DisenoDef('aurora', 'Aurora', false),
    DisenoDef('atardecer', 'Atardecer', false),
    DisenoDef('sakura', 'Sakura', false),
    DisenoDef('oceano', 'Océano', false),
    DisenoDef('bosque', 'Bosque', false),
    DisenoDef('medianoche', 'Medianoche', false),
    DisenoDef('vinilo', 'Vinilo', true),
    DisenoDef('neon', 'Neón', true),
    DisenoDef('cristal', 'Cristal', true),
    DisenoDef('polaroid', 'Polaroid', true),
    DisenoDef('ecualizador', 'Ecualizador', true),
    DisenoDef('cassette', 'Cassette', true),
    DisenoDef('minimal', 'Minimal', true),
    DisenoDef('holograma', 'Holograma', true),
    DisenoDef('revista', 'Revista', true),
    DisenoDef('ondas', 'Ondas', true),
  ];

  static final List<String> claves = List.unmodifiable([for (final d in todos) d.clave]);

  /// Los exclusivos de donadores (en el orden del servidor: historia_estilos_donador). Los seis primeros
  /// son de supabase/disenos_donador.sql; los seis últimos, más sobrios, de disenos_donador_2.sql.
  static const exclusivos = [
    DisenoDef('aurora_boreal', 'Aurora boreal', true),
    DisenoDef('cosmos', 'Galaxia', true),
    DisenoDef('fuego_liquido', 'Fuego líquido', true),
    DisenoDef('disco_oro', 'Disco de oro', true),
    DisenoDef('lluvia_neon', 'Lluvia de neón', true),
    DisenoDef('prisma', 'Cristal prisma', true),
    DisenoDef('duotono', 'Duotono', true),
    DisenoDef('papel', 'Papel', true),
    DisenoDef('marmol', 'Mármol', true),
    DisenoDef('grano', 'Grano de película', true),
    DisenoDef('seda', 'Seda', true),
    DisenoDef('crepusculo', 'Crepúsculo', true),
  ];

  static final List<String> clavesExclusivas = List.unmodifiable([for (final d in exclusivos) d.clave]);

  static bool esExclusivo(String clave) => clavesExclusivas.contains(clave);

  /// El diseño de siempre más parecido (lo que publica el servidor si no hay beneficios).
  static String respaldo(String clave) => switch (clave) {
        'aurora_boreal' => 'aurora',
        'cosmos' => 'medianoche',
        'fuego_liquido' => 'atardecer',
        'disco_oro' => 'vinilo',
        'lluvia_neon' => 'neon',
        'prisma' => 'holograma',
        'duotono' => 'portada',
        'papel' => 'minimal',
        'marmol' => 'medianoche',
        'grano' => 'vinilo',
        'seda' => 'sakura',
        'crepusculo' => 'atardecer',
        _ => valido(clave),
      };

  /// Los nuevos que tienen dibujo propio (no son solo colores).
  static final List<String> nuevos = List.unmodifiable([for (final d in todos) if (d.nuevo) d.clave]);

  /// Como se enseñan en el selector: la carátula, luego los nuevos y al final los degradados.
  static final List<String> ordenSelector = List.unmodifiable([
    porDefecto,
    ...nuevos,
    for (final d in todos) if (!d.nuevo && d.clave != porDefecto) d.clave,
  ]);

  static String valido(Object? v) {
    final t = '${v ?? ''}'.trim().toLowerCase();
    return claves.contains(t) || clavesExclusivas.contains(t) ? t : porDefecto;
  }

  static String nombre(String clave) =>
      [...todos, ...exclusivos].firstWhere((d) => d.clave == clave, orElse: () => todos.first).nombre;
}

class DisenosNota {
  DisenosNota._();

  static const porDefecto = 'clasica';

  /// En el orden del servidor (nota_estilos).
  static const todos = [
    DisenoDef('clasica', 'Clásica', false),
    DisenoDef('degradado', 'Degradado', true),
    DisenoDef('neon', 'Neón', true),
    DisenoDef('cristal', 'Cristal', true),
    DisenoDef('vinilo', 'Vinilo', true),
    DisenoDef('pastel', 'Pastel', true),
    DisenoDef('noche', 'Noche', true),
    DisenoDef('fuego', 'Fuego', true),
    DisenoDef('holograma', 'Holograma', true),
    DisenoDef('minimal', 'Minimal', true),
  ];

  static final List<String> claves = List.unmodifiable([for (final d in todos) d.clave]);

  /// Los exclusivos de donadores (en el orden del servidor: nota_estilos_donador): cuatro animados y
  /// seis sobrios de color entero (supabase/disenos_donador_notas.sql).
  static const exclusivos = [
    DisenoDef('aurora_boreal', 'Aurora boreal', true),
    DisenoDef('cosmos', 'Galaxia', true),
    DisenoDef('oro', 'Oro', true),
    DisenoDef('prisma', 'Prisma', true),
    DisenoDef('duotono', 'Duotono', true),
    DisenoDef('papel', 'Papel', true),
    DisenoDef('atardecer', 'Atardecer', true),
    DisenoDef('marmol', 'Mármol', true),
    DisenoDef('seda', 'Seda', true),
    DisenoDef('tinta', 'Tinta', true),
  ];

  static final List<String> clavesExclusivas = List.unmodifiable([for (final d in exclusivos) d.clave]);

  static bool esExclusivo(String clave) => clavesExclusivas.contains(clave);

  /// El diseño de siempre más parecido (lo que publica el servidor si no hay beneficios: nota_diseno_respaldo).
  static String respaldo(String clave) => switch (clave) {
        'aurora_boreal' || 'cosmos' || 'tinta' => 'noche',
        'oro' || 'seda' => 'vinilo',
        'prisma' => 'holograma',
        'duotono' || 'atardecer' => 'degradado',
        'papel' || 'marmol' => 'minimal',
        _ => valido(clave),
      };

  static String valido(Object? v) {
    final t = '${v ?? ''}'.trim().toLowerCase();
    return claves.contains(t) || clavesExclusivas.contains(t) ? t : porDefecto;
  }

  static String nombre(String clave) =>
      [...todos, ...exclusivos].firstWhere((d) => d.clave == clave, orElse: () => todos.first).nombre;
}
