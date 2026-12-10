import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../nucleo/fondo_app.dart';
import '../../nucleo/mascota_app.dart';
import '../../nucleo/mascota_hecha.dart';
import '../../nucleo/nube.dart' show ErrorNube, SinConexion;
import '../servicios.dart';
import '../tema.dart';
import 'donar.dart';
import 'perfil_comun.dart';


/// «Mascotita del reproductor»: se elige el personaje que camina sobre la barra
/// de la canción. Exclusivo para donadores y fundadores de Caudal.
class MascotaPagina extends StatefulWidget {
  const MascotaPagina({super.key});

  @override
  State<MascotaPagina> createState() => _MascotaPaginaState();
}

class _MascotaPaginaState extends State<MascotaPagina> {
  @override
  void initState() {
    super.initState();
    MascotaApp.i.cargarCatalogo();
    // las propias y si soy del equipo, al día (sin esperar: lo guardado ya se ve)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      try {
        final social = socialDe(context);
        if (social != null) unawaited(MascotaApp.i.actualizarPropias(social));
      } catch (_) {
        // sin los servicios de la app (o sin sesión): se queda lo guardado
      }
    });
  }

  Future<void> _crear() async {
    final s = Caudal.leer(context);
    final social = socialDe(context);
    if (social == null) {
      s.avisar('Para crear una mascotita necesitas conexión a internet.');
      return;
    }
    final r = await FilePicker.pickFiles(type: FileType.image, withData: true);
    final bytes = r?.files.firstOrNull?.bytes;
    if (bytes == null || !mounted) return;
    final nombre = (r!.files.first.name.split('.').first).replaceAll(RegExp(r'[_-]+'), ' ').trim();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: C.panel,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _CrearMascota(bytes: bytes, nombre: nombre.length > 40 ? nombre.substring(0, 40) : nombre),
    );
  }

  Future<void> _opciones(Mascota x) async {
    final s = Caudal.leer(context);
    final social = socialDe(context);
    if (social == null) {
      s.avisar('Para cambiarla necesitas conexión a internet.');
      return;
    }
    final eleccion = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: C.panel,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: Icon(x.paraTodos ? Icons.lock_outline_rounded : Icons.public_rounded),
            title: Text(x.paraTodos ? 'Dejarla solo para mí' : 'Compartirla con todos'),
            subtitle: Text(x.paraTodos
                ? 'Solo tú la verás y la podrás elegir.'
                : 'Aparecerá en esta lista para todos; la eligen los donadores y fundadores.'),
            onTap: () => Navigator.pop(c, 'compartir'),
          ),
          ListTile(
            leading: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
            title: const Text('Borrarla'),
            onTap: () => Navigator.pop(c, 'borrar'),
          ),
        ]),
      ),
    );
    if (eleccion == null) return;
    try {
      if (eleccion == 'compartir') {
        await MascotaApp.i.compartirPropia(social, x, !x.paraTodos);
        s.avisar(x.paraTodos ? 'Listo: ahora es solo tuya.' : 'Listo: ya la ven todos.');
      } else {
        await MascotaApp.i.borrarPropia(social, x);
        s.avisar('Se borró «${x.nombre}».');
      }
    } catch (e) {
      s.avisar(e is ErrorNube ? e.mensaje : 'No se pudo. Revisa tu conexión y vuelve a intentarlo.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([MascotaApp.i, FondoApp.i]),
      builder: (context, _) {
        final m = MascotaApp.i;
        final puede = m.puede;
        final suyas = m.tieneExclusivas;
        return Scaffold(
          appBar: AppBar(title: const Text('Mascotita del reproductor')),
          body: ListView(
            padding: const EdgeInsets.all(Esp.l),
            children: [
              _Aviso(puede: puede, titulo: FondoApp.i.titulo, suyas: suyas),
              if (!puede && !m.soyEquipo) const Padding(padding: EdgeInsets.only(top: Esp.s), child: AvisoDonar()),
              if (m.soyEquipo) ...[
                const SizedBox(height: Esp.m),
                _CrearBoton(alTocar: _crear),
              ],
              if (m.actual?.esPropia == true)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: m.enFondo,
                  onChanged: m.ponerEnFondo,
                  title: const Text('También como personaje del fondo', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text('Aparece en la esquina de la app y baila con la música. Lo arrastras a donde quieras.'),
                ),
              const SizedBox(height: Esp.l),
              Opacity(
                opacity: puede || suyas ? 1 : 0.45,
                child: IgnorePointer(
                  ignoring: !puede && !suyas,
                  child: GridView.count(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    crossAxisCount: MediaQuery.sizeOf(context).width > 600 ? 5 : 3,
                    mainAxisSpacing: Esp.s,
                    crossAxisSpacing: Esp.s,
                    childAspectRatio: 0.88,
                    children: [
                      _Casilla(
                        nombre: 'Ninguna',
                        elegida: m.clave.isEmpty,
                        icono: const Icon(Icons.block_rounded, size: 34, color: C.texto3),
                        alTocar: () => m.elegir(''),
                      ),
                      for (final x in m.disponibles)
                        Opacity(
                          opacity: m.puedeElegir(x) ? 1 : 0.4,
                          child: IgnorePointer(
                            ignoring: !m.puedeElegir(x),
                            child: _Casilla(
                              nombre: x.nombre,
                              elegida: m.clave == x.clave,
                              icono: _Miniatura(mascota: x),
                              alTocar: () => m.elegir(x.clave),
                              // las mías: mantener pulsado para compartirla o borrarla
                              alMantener: x.mia ? () => _opciones(x) : null,
                              marca: x.mia ? (x.paraTodos ? Icons.public_rounded : Icons.person_rounded) : null,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Aviso extends StatelessWidget {
  const _Aviso({required this.puede, required this.titulo, this.suyas = false});
  final bool puede;
  final String titulo;

  /// La cuenta tiene una mascota solo suya (aunque no sea donadora).
  final bool suyas;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(Esp.l),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: C.superficie,
        border: Border.all(color: C.borde),
      ),
      child: Row(children: [
        Icon(puede || suyas ? Icons.pets_rounded : Icons.lock_outline_rounded, color: puede || suyas ? C.acento : C.texto2, size: 26),
        const SizedBox(width: Esp.m),
        Expanded(
          child: Text(
            puede
                ? '${titulo.isEmpty ? 'Tu mascotita' : titulo}: elige quién camina por la barra de la canción mientras suena la música.'
                : suyas
                    ? 'Tienes una mascotita solo tuya: elígela y caminará por la barra de la canción. Las demás son para donadores y fundadores de Caudal.'
                    : 'Exclusiva para donadores y fundadores de Caudal. Con tu apoyo, un amiguito camina por la barra de la canción.',
            style: TextStyle(fontSize: 14, height: 1.4, color: C.texto2),
          ),
        ),
      ]),
    );
  }
}

class _Casilla extends StatelessWidget {
  const _Casilla({
    required this.nombre,
    required this.elegida,
    required this.icono,
    required this.alTocar,
    this.alMantener,
    this.marca,
  });
  final String nombre;
  final bool elegida;
  final Widget icono;
  final VoidCallback alTocar;
  final VoidCallback? alMantener;

  /// Un iconito en la esquina (las mascotitas propias: solo mía o compartida).
  final IconData? marca;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: elegida,
      label: nombre,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: alTocar,
        onLongPress: alMantener,
        child: Container(
          padding: const EdgeInsets.all(Esp.s),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            color: elegida ? C.acento.withValues(alpha: 0.16) : C.superficie2.withValues(alpha: 0.6),
            border: Border.all(color: elegida ? C.acento : C.borde, width: elegida ? 2 : 1),
          ),
          child: Column(children: [
            Expanded(
              child: Stack(children: [
                Positioned.fill(child: Center(child: icono)),
                if (marca != null) Positioned(top: 0, right: 0, child: Icon(marca, size: 14, color: C.acento)),
              ]),
            ),
            const SizedBox(height: Esp.xs),
            Text(nombre,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, fontWeight: elegida ? FontWeight.w900 : FontWeight.w700, color: C.texto)),
          ]),
        ),
      ),
    );
  }
}

/// El primer cuadro de la hoja (la hoja trae [Mascota.cuadros] lado a lado), en pixel art nítido.
class _Miniatura extends StatelessWidget {
  const _Miniatura({required this.mascota});
  final Mascota mascota;

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: FittedBox(
        fit: BoxFit.contain,
        child: SizedBox(
          width: mascota.ancho * 3.0,
          height: mascota.alto * 3.0,
          child: OverflowBox(
            alignment: Alignment.centerLeft,
            minWidth: 0,
            maxWidth: double.infinity,
            child: Image(
              image: mascota.proveedor,
              width: mascota.ancho * mascota.cuadros * 3.0,
              height: mascota.alto * 3.0,
              fit: BoxFit.fill,
              filterQuality: filtroMascota(mascota.densidad),
              excludeFromSemantics: true,
            ),
          ),
        ),
      ),
    );
  }
}


/// El botón del equipo de Caudal: convertir una imagen propia en mascotita.
class _CrearBoton extends StatelessWidget {
  const _CrearBoton({required this.alTocar});
  final VoidCallback alTocar;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: alTocar,
          child: Container(
            padding: const EdgeInsets.all(Esp.l),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: C.acento.withValues(alpha: 0.7), width: 1.5),
              color: C.acento.withValues(alpha: 0.08),
            ),
            child: Row(children: [
              Icon(Icons.add_photo_alternate_rounded, color: C.acento, size: 28),
              const SizedBox(width: Esp.m),
              const Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Crea una mascotita con tu imagen',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: C.texto)),
                  SizedBox(height: 2),
                  Text('Le quitamos el fondo y la hacemos bailar. Camina por la barra y sale en el fondo de la app.',
                      style: TextStyle(fontSize: 12.5, height: 1.35, color: C.texto2)),
                ]),
              ),
            ]),
          ),
        ),
      );
}

/// Convertir la imagen elegida: vista previa bailando, estilo (suave o pixel), nombre y si es
/// para todos. Convertir corre fuera del hilo de la pantalla (no traba nada, tampoco la música).
class _CrearMascota extends StatefulWidget {
  const _CrearMascota({required this.bytes, required this.nombre});
  final Uint8List bytes;
  final String nombre;

  @override
  State<_CrearMascota> createState() => _CrearMascotaState();
}

class _CrearMascotaState extends State<_CrearMascota> {
  late final _nombre = TextEditingController(text: widget.nombre);
  bool _pixel = false;
  bool _paraTodos = false;
  bool _subiendo = false;
  MascotaHecha? _hecha;
  String _error = '';
  int _turno = 0;

  @override
  void initState() {
    super.initState();
    _convertir();
  }

  @override
  void dispose() {
    _nombre.dispose();
    super.dispose();
  }

  Future<void> _convertir() async {
    final turno = ++_turno;
    setState(() {
      _hecha = null;
      _error = '';
    });
    try {
      final h = await hacerMascotaAparte(PedidoMascota(widget.bytes, pixel: _pixel));
      if (mounted && turno == _turno) setState(() => _hecha = h);
    } catch (e) {
      if (mounted && turno == _turno) {
        setState(() => _error = e is FormatException ? e.message : 'No se pudo convertir esa imagen. Prueba con otra.');
      }
    }
  }

  Future<void> _guardar() async {
    final h = _hecha;
    final social = socialDe(context);
    if (h == null || _subiendo || social == null) return;
    final s = Caudal.leer(context);
    setState(() => _subiendo = true);
    try {
      await MascotaApp.i.crearPropia(social, h, _nombre.text, paraTodos: _paraTodos);
      if (!mounted) return;
      Navigator.pop(context);
      s.avisar('¡Lista! «${_nombre.text.trim().isEmpty ? 'Tu mascotita' : _nombre.text.trim()}» ya camina por la barra.');
    } on SinConexion {
      s.avisar('Sin conexión: no se pudo guardar. Vuelve a intentarlo cuando tengas internet.');
    } catch (e) {
      s.avisar(e is ErrorNube ? e.mensaje : 'No se pudo guardar la mascotita. Vuelve a intentarlo.');
    } finally {
      if (mounted) setState(() => _subiendo = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = _hecha;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Tu mascotita', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: C.texto)),
        const SizedBox(height: 12),
        Container(
          height: 170,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            gradient: LinearGradient(colors: [C.superficie2, C.acento.withValues(alpha: 0.18)]),
          ),
          alignment: Alignment.center,
          child: _error.isNotEmpty
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(_error, textAlign: TextAlign.center, style: const TextStyle(color: C.texto2)),
                )
              : h == null
                  ? const CircularProgressIndicator()
                  : _VistaPrevia(hecha: h, key: ValueKey(h)),
        ),
        if (h != null && !h.sinFondo)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('Esta imagen no tiene un fondo liso: la dejamos como pegatina. Con un PNG sin fondo o un dibujo sobre un color parejo queda recortada.',
                style: TextStyle(fontSize: 12, height: 1.35, color: C.texto2)),
          ),
        const SizedBox(height: 12),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('Tal cual'), icon: Icon(Icons.brush_rounded)),
            ButtonSegment(value: true, label: Text('Pixel art'), icon: Icon(Icons.grid_on_rounded)),
          ],
          selected: {_pixel},
          onSelectionChanged: _subiendo
              ? null
              : (v) {
                  setState(() => _pixel = v.first);
                  _convertir();
                },
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _nombre,
          maxLength: 40,
          decoration: const InputDecoration(labelText: 'Nombre', counterText: ''),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _paraTodos,
          onChanged: _subiendo ? null : (v) => setState(() => _paraTodos = v),
          title: const Text('Compartirla con todos'),
          subtitle: const Text('Si no, solo tú la ves. Puedes cambiarlo después manteniéndola pulsada.'),
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: h == null || _subiendo ? null : _guardar,
          icon: _subiendo
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.pets_rounded),
          label: Text(_subiendo ? 'Guardando…' : 'Crear mascotita'),
        ),
      ]),
    );
  }
}

/// La hoja recién hecha, bailando cuadro a cuadro.
class _VistaPrevia extends StatefulWidget {
  const _VistaPrevia({super.key, required this.hecha});
  final MascotaHecha hecha;

  @override
  State<_VistaPrevia> createState() => _VistaPreviaState();
}

class _VistaPreviaState extends State<_VistaPrevia> {
  int _cuadro = 0;
  Timer? _reloj;

  @override
  void initState() {
    super.initState();
    _reloj = Timer.periodic(const Duration(milliseconds: 180), (_) {
      if (mounted) setState(() => _cuadro = (_cuadro + 1) % widget.hecha.cuadros);
    });
  }

  @override
  void dispose() {
    _reloj?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final h = widget.hecha;
    const escala = 2.6;
    final w = h.ancho * escala, alto = h.alto * escala;
    return SizedBox(
      width: w,
      height: alto,
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: 0,
          maxWidth: double.infinity,
          child: Transform.translate(
            offset: Offset(-_cuadro * w, 0),
            child: Image.memory(
              h.hoja,
              width: w * h.cuadros,
              height: alto,
              fit: BoxFit.fill,
              filterQuality: filtroMascota(h.densidad),
              gaplessPlayback: true,
            ),
          ),
        ),
      ),
    );
  }
}
