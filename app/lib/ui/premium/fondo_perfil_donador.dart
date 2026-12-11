import 'package:flutter/material.dart';

import '../../nucleo/beneficios_donador.dart';
import '../../nucleo/premium.dart';
import '../../nucleo/social.dart' show Social;
import '../paginas/perfil_comun.dart' show GifSiempreAnimado, socialDe;
import '../servicios.dart';
import 'fondos_animados.dart';

/// El fondo animado de la cabecera de un perfil (va encima de la imagen de fondo de siempre). Si la
/// persona no tiene uno (o no se puede ver), no ocupa nada y se ve la imagen de siempre.
///
/// El mío sale de lo elegido en el teléfono (se ve al instante al cambiarlo); el de otros se pregunta al
/// servidor (`fondo_perfil_donador`), que ya filtra bloqueos, perfiles privados, reportes y beneficios
/// vencidos. Lo último sabido de cada perfil se recuerda mientras la app está abierta, para que al volver
/// a un perfil no parpadee.
class FondoPerfilDonador extends StatefulWidget {
  const FondoPerfilDonador({super.key, required this.usuario, required this.color, this.esMio = false, this.velo = 0.55});
  final String usuario;
  final Color color;
  final bool esMio;

  /// Lo oscuro del velo de abajo (el mismo que la imagen de fondo, para que el panel se lea igual).
  final double velo;

  static final Map<String, FondoPerfil?> _sabidos = {};

  /// Para las pruebas.
  @visibleForTesting
  static void olvidar() => _sabidos.clear();

  @override
  State<FondoPerfilDonador> createState() => _FondoPerfilDonadorState();
}

class _FondoPerfilDonadorState extends State<FondoPerfilDonador> {
  FondoPerfil? _otro;

  String get _clave => widget.usuario.trim().toLowerCase();

  @override
  void initState() {
    super.initState();
    _otro = FondoPerfilDonador._sabidos[_clave];
    WidgetsBinding.instance.addPostFrameCallback((_) => _cargar());
  }

  @override
  void didUpdateWidget(covariant FondoPerfilDonador old) {
    super.didUpdateWidget(old);
    if (old.usuario != widget.usuario || old.esMio != widget.esMio) {
      _otro = FondoPerfilDonador._sabidos[_clave];
      _cargar();
    }
  }

  Social? get _social {
    try {
      return socialDe(context);
    } catch (_) {
      return null;
    }
  }

  Future<void> _cargar() async {
    if (!mounted) return;
    final s = _social;
    if (s == null) return;
    if (widget.esMio) {
      String cuenta = '';
      try {
        cuenta = Caudal.leer(context).cuenta.id;
      } catch (_) {}
      await MisBeneficiosDonador.i.cargar(cuenta, s);
      return;
    }
    final f = await FondoPerfil.cargar(s, _clave);
    FondoPerfilDonador._sabidos[_clave] = f;
    if (mounted) setState(() => _otro = f);
  }

  Future<void> _reportar() async {
    final s = _social;
    if (s == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        icon: const Icon(Icons.outlined_flag_rounded),
        title: const Text('Reportar este fondo', textAlign: TextAlign.center),
        content: const Text(
            'Si el GIF de este perfil es ofensivo o inapropiado, avísanos. Con varios reportes se oculta hasta que '
            'el equipo de Caudal lo revise.',
            textAlign: TextAlign.center),
        actions: [
          TextButton(onPressed: () => Navigator.of(c).pop(false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.of(c).pop(true), child: const Text('Reportar')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final mensaje = await FondoPerfil.reportar(s, _clave, 'inapropiado');
    if (!mounted) return;
    try {
      Caudal.leer(context).avisar(mensaje);
    } catch (_) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(mensaje)));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.esMio) return _dibujar(_otro);
    return ListenableBuilder(
      listenable: Listenable.merge([MisBeneficiosDonador.i, Premium.i]),
      builder: (context, _) => _dibujar(Premium.i.activo ? MisBeneficiosDonador.i.fondoPerfil : null),
    );
  }

  Widget _dibujar(FondoPerfil? f) {
    if (f == null) return const SizedBox.shrink();
    return Stack(fit: StackFit.expand, children: [
      // un GIF propio se mueve aunque la app esté con «quitar animaciones» (los fondos de la app, no)
      GifSiempreAnimado(activo: f.propio, child: FondoAnimado(clave: f.fondo, color: widget.color, url: f.urlCompleta)),
      IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.black.withValues(alpha: 0.18), Colors.black.withValues(alpha: widget.velo)],
            ),
          ),
        ),
      ),
      if (f.propio && !widget.esMio)
        Positioned(
          left: 8,
          bottom: 6,
          child: IconButton(
            tooltip: 'Reportar este fondo',
            onPressed: _reportar,
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.outlined_flag_rounded, size: 18, color: Colors.white.withValues(alpha: 0.7)),
          ),
        ),
    ]);
  }
}

