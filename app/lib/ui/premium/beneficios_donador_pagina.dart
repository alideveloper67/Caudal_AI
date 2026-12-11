import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../nucleo/beneficios_donador.dart';
import '../../nucleo/gif_perfil.dart';
import '../../nucleo/nube.dart';
import '../../nucleo/pantalla_bloqueo_caudal.dart';
import '../../nucleo/premium.dart';
import '../../nucleo/social.dart' show Social;
import '../../nucleo/tonos_aviso.dart';
import '../paginas/donar.dart';
import '../paginas/gif_buscador.dart';
import '../paginas/perfil_comun.dart' show AvatarPerfil, socialDe, textoSinConexion;
import '../servicios.dart';
import '../tema.dart';
import 'cancion_perfil_ui.dart';
import 'canje_pase.dart';
import 'distintivos_donador_ui.dart';
import 'estilo_premium.dart';
import 'fondos_animados.dart';
import 'marcos.dart';
import 'pantalla_bloqueo_ui.dart';

/// «Beneficios de donador»: el número de donador, el fondo animado del perfil, la fuente del nombre y
/// las notas (con la vista previa en vivo arriba) y el tono con el que suenan tus mensajes (con escucha previa).
///
/// Con beneficios, tocar una opción la aplica y la guarda. Sin ellos se puede probar todo en la vista
/// previa (con candado en cada opción) y se invita a donar.
class BeneficiosDonadorPagina extends StatefulWidget {
  const BeneficiosDonadorPagina({super.key, this.elegirArchivo, this.escucha, this.mostrarPantallaBloqueo});

  /// Para las pruebas: enseñar la sección de la pantalla de bloqueo aunque no sea Android.
  final bool? mostrarPantallaBloqueo;

  /// Para las pruebas: en vez de abrir el selector de archivos, devuelve estos bytes.
  final Future<Uint8List?> Function()? elegirArchivo;

  /// Para las pruebas: quién toca la escucha previa de los tonos.
  final EscuchaTono? escucha;

  static Future<void> abrir(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BeneficiosDonadorPagina()));

  @override
  State<BeneficiosDonadorPagina> createState() => _BeneficiosDonadorPaginaState();
}

class _BeneficiosDonadorPaginaState extends State<BeneficiosDonadorPagina> {
  final _mis = MisBeneficiosDonador.i;
  late String _fondo = _mis.fondo;
  late String _fuente = _mis.fuente;
  final _miTono = MiTonoAviso.i;
  late String _tono = _miTono.tono;
  late final EscuchaTono _escucha = widget.escucha ?? EscuchaTono.i;
  Uint8List? _gifNuevo;
  String _foto = '';
  bool _guardando = false;
  GifBuscador? _gifs;

  @override
  void initState() {
    super.initState();
    _mis.addListener(_alCambiar);
    _miTono.addListener(_alCambiar);
    WidgetsBinding.instance.addPostFrameCallback((_) => _cargar());
  }

  @override
  void dispose() {
    _mis.removeListener(_alCambiar);
    _miTono.removeListener(_alCambiar);
    unawaited(_escucha.soltar());
    _gifs?.cerrar();
    super.dispose();
  }

  /// Lo que llega del servidor reemplaza la vista previa solo si es de donador (si no, se respeta lo que
  /// está probando).
  void _alCambiar() {
    if (!mounted || !Premium.i.activo || _guardando) return;
    setState(() {
      _fondo = _mis.fondo;
      _fuente = _mis.fuente;
      _tono = _miTono.tono;
    });
  }

  Social? get _social {
    try {
      return socialDe(context);
    } catch (_) {
      return null;
    }
  }

  Future<void> _cargar() async {
    final s = _social;
    if (s == null) return;
    var cuenta = '';
    try {
      cuenta = Caudal.leer(context).cuenta.id;
    } catch (_) {}
    unawaited(s.miPerfilEditable().then((p) {
      if (mounted) setState(() => _foto = p.fotoUrl);
    }).catchError((_) {}));
    await Future.wait([_mis.cargar(cuenta, s), _miTono.cargar(cuenta, s)]);
  }

  String get _nombre {
    try {
      final c = Caudal.leer(context).cuenta;
      return c.nombre.trim().isNotEmpty ? c.nombre.trim() : c.usuario;
    } catch (_) {
      return 'Tu nombre';
    }
  }

  String get _usuario {
    try {
      return Caudal.leer(context).cuenta.usuario;
    } catch (_) {
      return '';
    }
  }

  void _aviso(String t) {
    try {
      Caudal.leer(context).avisar(t);
    } catch (_) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t)));
    }
  }

  void _bloqueado() => _aviso('Es exclusivo de donadores: dona o canjea un código de prueba para usarlo.');

  // ------------------------------------------------------------ elegir

  Future<void> _elegirFondo(String clave) async {
    if (clave == BeneficiosDonador.fondoPropio && _mis.url.isEmpty && _gifNuevo == null) return _gifPropio();
    final antes = _fondo;
    setState(() => _fondo = clave);
    if (!Premium.i.activo) {
      if (clave != BeneficiosDonador.sinFondo) _bloqueado();
      return;
    }
    await _guardar(() => _mis.guardarFondo(_social!, clave), () => _fondo = antes);
  }

  Future<void> _elegirFuente(String clave) async {
    final antes = _fuente;
    setState(() => _fuente = clave);
    if (!Premium.i.activo) {
      if (clave != BeneficiosDonador.fuentePorDefecto) _bloqueado();
      return;
    }
    await _guardar(() => _mis.guardarFuente(_social!, clave), () => _fuente = antes);
  }

  /// Tocar un tono siempre lo hace sonar; con beneficios además se guarda.
  Future<void> _elegirTono(String clave) async {
    unawaited(_escucha.escuchar(clave));
    final antes = _tono;
    setState(() => _tono = clave);
    if (!Premium.i.activo) {
      if (clave != TonosAviso.normal) _bloqueado();
      return;
    }
    if (clave == antes) return;
    await _guardar(() => _miTono.guardar(_social!, clave), () => _tono = antes);
  }

  Future<void> _guardar(Future<void> Function() accion, void Function() deshacer) async {
    if (_social == null) {
      setState(deshacer);
      return _aviso(textoSinConexion(context));
    }
    setState(() => _guardando = true);
    try {
      await accion();
    } on ErrorNube catch (e) {
      if (mounted) {
        setState(deshacer);
        _aviso(e.mensaje);
      }
    } catch (_) {
      if (mounted) {
        setState(deshacer);
        _aviso('No se pudo guardar. Revisa tu internet e inténtalo otra vez.');
      }
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  /// El GIF propio: del teléfono o del buscador. Se prepara (≤ 6 s, recortado y reducido) y se sube.
  Future<void> _gifPropio() async {
    if (!Premium.i.activo) {
      setState(() => _fondo = BeneficiosDonador.fondoPropio);
      return _bloqueado();
    }
    final origen = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      backgroundColor: C.superficie,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(Esp.xl, 0, Esp.xl, Esp.m),
            child: Text('Un GIF de hasta 6 segundos. Se ve sin sonido y en bucle, y lo ven todos los que visitan tu perfil.',
                textAlign: TextAlign.center, style: EstiloPremium.descripcion),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Elegir un GIF de mi teléfono'),
            onTap: () => Navigator.of(c).pop('archivo'),
          ),
          ListTile(
            leading: const Icon(Icons.gif_box_outlined),
            title: const Text('Buscar un GIF'),
            onTap: () => Navigator.of(c).pop('buscar'),
          ),
          const SizedBox(height: Esp.s),
        ]),
      ),
    );
    if (origen == null || !mounted) return;
    Uint8List? bytes;
    try {
      if (origen == 'archivo') {
        if (widget.elegirArchivo != null) {
          bytes = await widget.elegirArchivo!();
        } else {
          final r = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['gif'], withData: true);
          bytes = r?.files.firstOrNull?.bytes;
        }
      } else {
        _gifs ??= GifBuscador();
        if (!mounted) return;
        bytes = await showModalBottomSheet<Uint8List>(
          context: context,
          useRootNavigator: true,
          isScrollControlled: true,
          useSafeArea: true,
          backgroundColor: C.superficie,
          shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
          builder: (_) => HojaBuscarGif(buscador: _gifs!, esFoto: false),
        );
      }
    } catch (_) {
      bytes = null;
      _aviso('No se pudo abrir ese archivo. Prueba con otro.');
    }
    if (bytes == null || !mounted) return;
    setState(() => _guardando = true);
    try {
      final gif = await BeneficiosDonador.prepararGif(bytes);
      if (!mounted) return;
      setState(() {
        _gifNuevo = gif;
        _fondo = BeneficiosDonador.fondoPropio;
      });
      final s = _social;
      if (s == null) throw ErrorNube(textoSinConexion(context));
      await _mis.subirFondoPropio(s, gif);
      _aviso('Listo: tu GIF ya es el fondo de tu perfil.');
    } on ErrorNube catch (e) {
      if (mounted) {
        setState(() {
          _gifNuevo = null;
          _fondo = _mis.fondo;
        });
        _aviso(e.mensaje);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _gifNuevo = null;
          _fondo = _mis.fondo;
        });
        _aviso(GifPerfil.ilegible);
      }
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  Future<void> _canjear() async {
    final r = await mostrarCanjePase(context);
    if (r == null || !mounted) return;
    await _cargar();
  }

  // ------------------------------------------------------------ pantalla

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([Premium.i, FuentesDonador.i]),
      builder: (context, _) {
        final activo = Premium.i.activo;
        return Scaffold(
          appBar: AppBar(
            backgroundColor: C.barraVivo,
            surfaceTintColor: Colors.transparent,
            title: const Text('Beneficios de donador', style: estiloTituloBarra),
          ),
          body: ListView(padding: const EdgeInsets.fromLTRB(Esp.lado, 0, Esp.lado, 48), children: [
            _VistaPrevia(
              nombre: _nombre,
              usuario: _usuario,
              foto: _foto,
              fondo: _fondo,
              url: _mis.url.isEmpty ? '' : FondoPerfil(fondo: 'propio', url: _mis.url, cambio: _mis.cambio).urlCompleta,
              gif: _gifNuevo,
              fuente: _fuente,
              distintivo: _distintivoVista(),
              guardando: _guardando,
            ),
            const SizedBox(height: Esp.l),
            if (activo) _estado() else _invitacion(),
            const SizedBox(height: Esp.xl),
            const EncabezadoPremium('Tu número de donador',
                descripcion: 'Cada donador recibe un número por orden de llegada. Es tuyo: no cambia ni se le da a nadie más.'),
            const SizedBox(height: Esp.m),
            _numero(),
            const SizedBox(height: Esp.xl),
            const EncabezadoPremium('Fondo animado del perfil',
                descripcion: 'Se mueve detrás de tu foto. Lo ven todos los que visitan tu perfil.'),
            const SizedBox(height: Esp.m),
            if (_mis.oculto && _fondo == BeneficiosDonador.fondoPropio) ...[
              const AvisoPremium(
                icono: Icons.visibility_off_outlined,
                texto: 'Tu GIF está oculto por reportes',
                detalle: 'Mientras el equipo de Caudal lo revisa, solo lo ves tú. Puedes elegir otro fondo.',
              ),
              const SizedBox(height: Esp.m),
            ],
            Wrap(spacing: 10, runSpacing: 12, children: [
              for (final f in BeneficiosDonador.fondos) _tileFondo(f, activo),
            ]),
            const SizedBox(height: Esp.xl),
            const EncabezadoPremium('Fuente de tu nombre y tus notas',
                descripcion: 'Tu nombre en el perfil y el texto de tus notas musicales se ven con esta letra.'),
            const SizedBox(height: Esp.m),
            Wrap(spacing: 10, runSpacing: 12, children: [
              for (final f in BeneficiosDonador.fuentes) _tileFuente(f, activo),
            ]),
            const SizedBox(height: Esp.xl),
            const EncabezadoPremium('Tono de tus mensajes',
                descripcion: 'Cuando le escribes a alguien, en un chat o en un grupo, su teléfono suena con este tono. '
                    'Toca uno para escucharlo.'),
            const SizedBox(height: Esp.s),
            const Text('Suena en teléfonos Android, salvo que esa persona haya apagado «Tonos de donadores» '
                'en Ajustes › Notificaciones.', style: EstiloPremium.descripcion),
            const SizedBox(height: Esp.m),
            ListenableBuilder(
              listenable: _escucha,
              builder: (context, _) => Wrap(spacing: 10, runSpacing: 12, children: [
                for (final t in TonosAviso.tonos) _tileTono(t, activo),
              ]),
            ),
            const SizedBox(height: Esp.xl),
            const EncabezadoPremium('Canción de tu perfil',
                descripcion: 'Cuando alguien visita tu perfil, suena suave un tramo de hasta 30 segundos. Si esa persona '
                    'ya está escuchando música, no se la cortamos: le aparece un botón para oírla.'),
            const SizedBox(height: Esp.m),
            SeccionCancionPerfil(alBloqueado: _bloqueado),
            if (widget.mostrarPantallaBloqueo ?? PantallaBloqueoCaudal.i.disponible) ...[
              const SizedBox(height: Esp.xl),
              const EncabezadoPremium('Letra en la pantalla de bloqueo',
                  descripcion: 'Una pantalla de Caudal encima del bloqueo, con la letra en vivo. Solo en Android.'),
              const SizedBox(height: Esp.m),
              SeccionPantallaBloqueo(alBloqueado: _bloqueado),
            ],
            if (!activo || Premium.i.estado.esPrueba) ...[
              const SizedBox(height: Esp.xl),
              Center(
                child: TextButton.icon(
                  onPressed: _canjear,
                  icon: const Icon(Icons.confirmation_number_outlined, size: 18),
                  label: const Text('Tengo un código de prueba'),
                ),
              ),
            ],
          ]),
        );
      },
    );
  }

  /// En la vista previa: mi insignia si la tengo; si no, cómo se vería («Donador»).
  DistintivoDonador _distintivoVista() {
    final d = distintivoMio();
    return d.tieneInsignia ? d : const DistintivoDonador(tipo: 'donador');
  }

  Widget _estado() {
    final e = Premium.i.estado;
    if (e.esPrueba) {
      return const AvisoPremium(
        icono: Icons.hourglass_bottom_rounded,
        texto: 'Con tu código de prueba puedes usar el fondo, las fuentes y el tono.',
        detalle: 'El número de donador llega cuando donas.',
        resaltado: true,
      );
    }
    return const AvisoPremium(icono: Icons.verified_outlined, texto: 'Todo está desbloqueado para ti.', resaltado: true);
  }

  Widget _invitacion() => AvisoPremium(
        icono: Icons.lock_outline_rounded,
        texto: 'Exclusivo para donadores',
        detalle: 'Prueba cada fondo y cada fuente en la vista previa, y escucha cada tono. Para usarlos, dona con Yape '
            'o canjea un código de prueba.',
        acciones: [
          FilledButton.icon(
            onPressed: () => mostrarDonar(context),
            icon: const Icon(Icons.favorite_border_rounded, size: 18),
            label: const Text('Donar aquí'),
          ),
          OutlinedButton.icon(
            onPressed: _canjear,
            icon: const Icon(Icons.confirmation_number_outlined, size: 18),
            label: const Text('Tengo un código'),
          ),
        ],
      );

  Widget _numero() {
    final p = Premium.i;
    final mio = distintivoMio();
    final String titulo;
    final String texto;
    if (mio.fundador) {
      titulo = 'Fundador';
      texto = 'Los fundadores no llevan número: tu insignia dice «Fundador».';
    } else if (mio.tieneInsignia && mio.numero != null) {
      titulo = 'Donador #${mio.numero}';
      texto = 'Sale en tu perfil y, en pequeño, junto a tu nombre en los chats y en «Juntos».';
    } else if (mio.tieneInsignia) {
      titulo = 'Donador';
      texto = 'Tu número se está asignando. Vuelve a abrir esta pantalla en un momento.';
    } else if (_mis.numero != null) {
      titulo = 'Donador #${_mis.numero}';
      texto = 'Tu número sigue reservado para ti. Vuelve a verse en cuanto vuelvas a donar.';
    } else {
      titulo = 'Aún sin número';
      texto = p.estado.esPrueba
          ? 'El código de prueba no da número. Al donar recibes el siguiente número libre.'
          : 'Al donar recibes el siguiente número libre, y es tuyo para siempre.';
    }
    return TarjetaPremium(
      child: Row(children: [
        InsigniaDonador(distintivo: mio.tieneInsignia ? mio : const DistintivoDonador(tipo: 'donador'), animar: mio.tieneInsignia),
        const SizedBox(width: Esp.m),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(titulo, style: EstiloPremium.titulo),
            const SizedBox(height: 3),
            Text(texto, style: EstiloPremium.descripcion),
          ]),
        ),
      ]),
    );
  }

  Widget _tile({
    required String etiqueta,
    required bool seleccionada,
    required bool bloqueada,
    required VoidCallback alTocar,
    required Widget hijo,
    double ancho = 104,
    double alto = 72,
  }) {
    return Semantics(
      button: true,
      selected: seleccionada,
      label: '$etiqueta${bloqueada ? ', bloqueado: exclusivo de donadores' : ''}',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: _guardando ? null : alTocar,
        child: SizedBox(
          width: ancho,
          child: Column(children: [
            Stack(clipBehavior: Clip.none, children: [
              AnimatedContainer(
                duration: Mov.rapido,
                width: ancho,
                height: alto,
                decoration: BoxDecoration(
                  color: EstiloPremium.superficie,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: seleccionada ? C.acento : C.borde, width: seleccionada ? 2 : 1),
                ),
                child: ClipRRect(borderRadius: BorderRadius.circular(12.5), child: hijo),
              ),
              if (bloqueada)
                Positioned(
                  right: 5,
                  top: 5,
                  child: Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(color: EstiloPremium.superficieAlta, shape: BoxShape.circle, border: Border.all(color: C.borde)),
                    child: const Icon(Icons.lock_rounded, size: 11, color: C.texto2),
                  ),
                ),
            ]),
            const SizedBox(height: 5),
            Text(etiqueta,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 12, fontWeight: seleccionada ? FontWeight.w800 : FontWeight.w600, color: seleccionada ? C.texto : C.texto2)),
          ]),
        ),
      ),
    );
  }

  Widget _tileFondo(String clave, bool activo) {
    final elegido = _fondo == clave;
    final Widget hijo;
    if (clave == BeneficiosDonador.sinFondo) {
      hijo = const Center(child: Icon(Icons.block_rounded, color: C.texto2));
    } else if (clave == BeneficiosDonador.fondoPropio && _gifNuevo == null && _mis.url.isEmpty) {
      hijo = const Center(child: Icon(Icons.add_photo_alternate_outlined, color: C.texto2));
    } else {
      hijo = FondoAnimado(
        clave: clave,
        color: C.acento,
        animar: elegido,
        bytes: clave == BeneficiosDonador.fondoPropio ? _gifNuevo : null,
        url: clave == BeneficiosDonador.fondoPropio && _mis.url.isNotEmpty
            ? FondoPerfil(fondo: clave, url: _mis.url, cambio: _mis.cambio).urlCompleta
            : '',
      );
    }
    final propioConGif = clave == BeneficiosDonador.fondoPropio && (_gifNuevo != null || _mis.url.isNotEmpty);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      _tile(
        etiqueta: BeneficiosDonador.nombresFondo[clave] ?? clave,
        seleccionada: elegido,
        bloqueada: !activo && clave != BeneficiosDonador.sinFondo,
        alTocar: () => _elegirFondo(clave),
        hijo: hijo,
      ),
      if (propioConGif && activo)
        TextButton(
          onPressed: _guardando ? null : _gifPropio,
          style: TextButton.styleFrom(minimumSize: const Size(0, 32), padding: const EdgeInsets.symmetric(horizontal: 8)),
          child: const Text('Cambiar GIF'),
        ),
    ]);
  }

  Widget _tileFuente(FuenteDonadorDef f, bool activo) => _tile(
        etiqueta: f.nombre,
        seleccionada: _fuente == f.clave,
        bloqueada: !activo && f.clave != BeneficiosDonador.fuentePorDefecto,
        alTocar: () => _elegirFuente(f.clave),
        alto: 64,
        hijo: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(_nombre.split(' ').first,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: estiloConFuente(f.clave, const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: C.texto))),
          ),
        ),
      );

  Widget _tileTono(TonoAvisoDef t, bool activo) {
    final elegido = _tono == t.clave;
    final suena = _escucha.sonando == t.clave;
    return KeyedSubtree(
      key: ValueKey('tono_${t.clave}'),
      child: _tile(
        etiqueta: t.nombre,
        seleccionada: elegido,
        bloqueada: !activo && !t.normal,
        alTocar: () => _elegirTono(t.clave),
        alto: 56,
        hijo: Tooltip(
          message: t.detalle,
          child: Center(
            child: AnimatedSwitcher(
              duration: Mov.rapido,
              child: Icon(
                suena
                    ? Icons.graphic_eq_rounded
                    : t.normal
                        ? Icons.notifications_none_rounded
                        : Icons.music_note_rounded,
                key: ValueKey(suena),
                color: suena || elegido ? C.acento : C.texto2,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// La vista previa en vivo: la cabecera de tu perfil con el fondo, la insignia, tu nombre y una nota.
class _VistaPrevia extends StatelessWidget {
  const _VistaPrevia({
    required this.nombre,
    required this.usuario,
    required this.foto,
    required this.fondo,
    required this.url,
    required this.gif,
    required this.fuente,
    required this.distintivo,
    required this.guardando,
  });

  final String nombre, usuario, foto, fondo, url, fuente;
  final Uint8List? gif;
  final DistintivoDonador distintivo;
  final bool guardando;

  @override
  Widget build(BuildContext context) {
    final tono = C.acento;
    final hayFondo = fondo != BeneficiosDonador.sinFondo && !(fondo == BeneficiosDonador.fondoPropio && url.isEmpty && gif == null);
    return Semantics(
      label: 'Vista previa de tu perfil',
      child: Container(
        decoration: BoxDecoration(
          color: C.superficie,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: C.borde),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(children: [
          SizedBox(
            height: 196,
            child: Stack(clipBehavior: Clip.none, children: [
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: 150,
                child: Stack(fit: StackFit.expand, children: [
                  if (hayFondo)
                    FondoAnimado(clave: fondo, color: tono, url: url, bytes: gif)
                  else
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color.lerp(tono, C.fondo, 0.2)!, Color.lerp(tono, C.fondo, 0.75)!],
                        ),
                      ),
                    ),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x2E000000), Color(0x8C000000)],
                      ),
                    ),
                  ),
                  // una nota musical sobre la foto, con la fuente elegida
                  Positioned(right: 14, top: 18, child: _NotaMuestra(fuente: fuente, tono: tono)),
                  if (guardando)
                    const Positioned(
                      left: 14,
                      top: 14,
                      child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
                    ),
                ]),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(shape: BoxShape.circle, color: C.superficie),
                    child: AvatarPerfil(nombre: nombre, fotoUrl: foto, color: tono, radio: 40, marco: Premium.i.marcoEfectivo),
                  ),
                ),
              ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(Esp.l, Esp.s, Esp.l, Esp.xl),
            child: Column(children: [
              NombreEfecto(nombre,
                  efecto: Premium.i.efectoNombreEfectivo,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  estilo: estiloConFuente(fuente, const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, height: 1.15))),
              if (usuario.isNotEmpty) Text('@$usuario', style: estiloSecundario),
              const SizedBox(height: 12),
              InsigniaDonador(distintivo: distintivo),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _NotaMuestra extends StatelessWidget {
  const _NotaMuestra({required this.fuente, required this.tono});
  final String fuente;
  final Color tono;

  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(maxWidth: 150),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.95),
          borderRadius: BorderRadius.circular(16),
          boxShadow: [BoxShadow(color: tono.withValues(alpha: 0.35), blurRadius: 16, offset: const Offset(0, 4))],
        ),
        child: Text('Esta canción me arregla el día',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: estiloConFuente(fuente, const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, height: 1.15, color: Color(0xFF111318)))),
      );
}
