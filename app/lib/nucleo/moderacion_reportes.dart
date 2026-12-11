import 'beneficios_donador.dart' show BeneficiosDonador, FondoPerfil;
import 'historias.dart';
import 'nube.dart';

/// Lo que la gente reportó y espera que alguien de la moderación lo revise:
///
///   · Fondos de perfil propios (el GIF de un donador): supabase/donadores_beneficios.sql
///     (`fondos_reportados`, `revisar_fondo_perfil`). Hoy solo los dueños de Caudal.
///   · Historias destacadas: supabase/historias_destacadas.sql (`destacadas_reportadas`,
///     `destacadas_moderar`). Quien tiene el módulo «revision» (y los dueños).
///
/// Con 3 reportes de personas distintas, lo reportado se oculta solo hasta que alguien decida.
/// Aquí no se dibuja nada; los modelos son tolerantes.

String _s(Object? v) => v == null ? '' : '$v'.trim();
int _i(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;

/// Los motivos escritos (sin los vacíos ni repetidos), en el orden en que llegaron.
List<String> _motivos(Object? v) {
  final vistos = <String>{};
  return [
    for (final x in (v is List ? v : const []))
      if (_s(x).isNotEmpty && vistos.add(_s(x).toLowerCase())) _s(x),
  ];
}

/// Cuántos reportes ocultan algo hasta que se revise (lo mismo que el servidor).
const reportesParaOcultar = 3;

/// Un fondo de perfil propio con reportes.
class FondoReportado {
  const FondoReportado({required this.usuario, this.url = '', this.cambio, this.reportes = 0, this.motivos = const []});

  final String usuario;

  /// Ruta del GIF en el almacén (vacía si ya lo quitó).
  final String url;
  final DateTime? cambio;
  final int reportes;
  final List<String> motivos;

  /// ¿Ya está oculto para los demás? (3 reportes o más)
  bool get oculto => reportes >= reportesParaOcultar;

  /// Para dibujarlo con el mismo widget del perfil (null si ya no tiene GIF).
  FondoPerfil? get fondo => url.isEmpty ? null : FondoPerfil(fondo: BeneficiosDonador.fondoPropio, url: url, cambio: cambio);

  static FondoReportado? desde(Object? v) {
    if (v is! Map || _s(v['usuario']).isEmpty) return null;
    return FondoReportado(
      usuario: _s(v['usuario']),
      url: _s(v['url']),
      cambio: v['cambio'] == null ? null : DateTime.tryParse('${v['cambio']}'),
      reportes: _i(v['reportes']),
      motivos: _motivos(v['motivos']),
    );
  }

  static List<FondoReportado> lista(Object? v) => [for (final x in (v is List ? v : const [])) ?desde(x)];
}

/// Una historia destacada con reportes.
class DestacadaReportada {
  const DestacadaReportada({required this.historia, required this.usuario, this.retirada = false, this.reportes = 0, this.motivos = const []});

  /// La historia tal como se ve (su `id` es el de la historia destacada).
  final Historia historia;
  final String usuario;

  /// ¿Ya está oculta para los demás? (por 3 reportes)
  final bool retirada;
  final int reportes;
  final List<String> motivos;

  int get id => historia.id;

  static DestacadaReportada? desde(Object? v) {
    if (v is! Map) return null;
    final h = Historia.desde(v);
    if (h == null) return null;
    return DestacadaReportada(
      historia: h,
      usuario: _s(v['usuario']),
      retirada: v['retirada'] == true,
      reportes: _i(v['reportes']),
      motivos: _motivos(v['motivos']),
    );
  }

  static List<DestacadaReportada> lista(Object? v) => [for (final x in (v is List ? v : const [])) ?desde(x)];
}

/// Llama al servidor. Los errores salen tal cual ([ErrorNube] con un mensaje legible, [SinConexion]).
class ReportesApi {
  ReportesApi(this._llamar);
  factory ReportesApi.de(Sesion sesion) => ReportesApi(sesion.rpc);

  final Future<dynamic> Function(String nombre, Map<String, dynamic> parametros) _llamar;

  Future<List<FondoReportado>> fondos() async => FondoReportado.lista(await _llamar('fondos_reportados', {}));

  /// [mantener] = true lo deja (y ese archivo ya no se puede volver a reportar); false lo quita.
  Future<void> revisarFondo(String usuario, {required bool mantener}) =>
      _llamar('revisar_fondo_perfil', {'p_usuario': usuario.trim().toLowerCase(), 'p_aprobar': mantener});

  Future<List<DestacadaReportada>> destacadas() async => DestacadaReportada.lista(await _llamar('destacadas_reportadas', {}));

  /// [mantener] = true la deja (los reportes ya no la ocultan); false la retira para todos.
  Future<void> moderarDestacada(int id, {required bool mantener}) =>
      _llamar('destacadas_moderar', {'p_item': id, 'p_retirar': !mantener});
}
