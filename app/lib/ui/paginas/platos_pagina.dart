// «Platos»: el DJ a mano en el teléfono. Dos platos con onda por bandas, BPM y tono (Camelot), CUE y
// puntos rápidos, bucles por pulsos, pitch con tono fijo, SYNC, empujar arrastrando la onda, ecualizador
// de 3 bandas y filtro, volumen de canal, crossfader con curvas, efectos (corte, barrido, freno, repetir)
// y grabar el set para pasarlo a un archivo con capítulos (y compartirlo o subirlo a la Comunidad).
//
// En vertical: plato A arriba, la mesa de mezcla en medio y el plato B abajo. En horizontal: los dos
// platos a los lados y la mesa en medio. Todo lo que se toca mide al menos 44 dp.
//
// Se abre desde el Mezclador (botón «Platos») y desde el menú de la Comunidad. En la web explica que es
// para la app (el navegador no tiene el motor que hace falta).

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../nucleo/analizador_ritmo.dart';
import '../../nucleo/catalogo.dart';
import '../../nucleo/coleccion.dart';
import '../../nucleo/onda_plato.dart';
import '../../nucleo/platos.dart';
import '../../nucleo/platos_control.dart';
import '../../nucleo/render_set.dart';
import '../../nucleo/ritmo.dart';
import '../../nucleo/set_grabado.dart';
import '../../reproduccion/motor_eleccion.dart';
import '../../reproduccion/motor_plato.dart';
import '../../reproduccion/reproductor.dart' show EstadoRepro;
import '../comunes.dart';
import '../servicios.dart';
import '../tema.dart';
import 'subir_musica_pagina.dart';

/// Cómo se saca la onda de detalle de un archivo (se cambia en las pruebas).
typedef CargarOndaPlato = Future<OndaPlato?> Function(String origen);

/// De dónde suena una pista (archivo o enlace), o null si no se puede (se cambia en las pruebas).
typedef OrigenDePista = Future<String?> Function(Json pista);

const _colorGraves = Color(0xFFFF5A36);
const _colorMedios = Color(0xFF35D07F);
const _colorAgudos = Color(0xFFBFE3FF);
const _colorCue = Color(0xFFFFB020);
const _coloresCues = [Color(0xFFFF4D6D), Color(0xFF35D07F), Color(0xFF4DA3FF), Color(0xFFFFB020)];

Color _colorPlato(String id) => id == 'a' ? C.acento : const Color(0xFFB69CFF);

class PlatosPagina extends StatefulWidget {
  const PlatosPagina({
    super.key,
    this.crearMotor,
    this.cargarOnda,
    this.origenDe,
    this.buscar,
    this.soloWeb = false,
    this.vigilar = true,
    this.reloj,
  });

  final CrearMotorPlato? crearMotor;
  final CargarOndaPlato? cargarOnda;
  final OrigenDePista? origenDe;
  final Future<List<Json>> Function(String texto)? buscar;

  /// Para las pruebas: verla como en la web.
  final bool soloWeb;

  /// Relojes de la mesa (deriva y efectos); las pruebas los apagan.
  final bool vigilar;

  /// Reloj de la mesa (segundos que solo avanzan); las pruebas ponen uno a mano.
  final double Function()? reloj;

  static Future<void> abrir(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PlatosPagina()));

  @override
  State<PlatosPagina> createState() => _PlatosPaginaState();
}

class _PlatosPaginaState extends State<PlatosPagina> with SingleTickerProviderStateMixin {
  MesaPlatos? _mesa;
  AnalizadorRitmo? _analizador;
  late final AnimationController _cuadro = AnimationController(vsync: this, duration: const Duration(seconds: 1));
  StreamSubscription<String>? _avisos;
  Timer? _relojGrabar;
  final Map<String, OndaPlato?> _onda = {'a': null, 'b': null};
  final Map<String, bool> _analizando = {'a': false, 'b': false};
  final Map<String, int> _pestana = {'a': 0, 'b': 0};
  final Map<String, double> _zoom = {'a': 6, 'b': 6};
  Map<String, Object?> _cuesGuardados = {};

  bool get _web => kIsWeb || widget.soloWeb;
  bool get _sinMpv => widget.crearMotor == null && EleccionMotor.actual == MotorSonido.android;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_mesa != null || _web || _sinMpv) return;
    final s = Caudal.leer(context);
    final mesa = _mesa = MesaPlatos(
      crearMotor: widget.crearMotor ?? crearMotorPlatoMpv,
      puedeTonoFijo: defaultTargetPlatform != TargetPlatform.iOS,
      guardarCues: _guardarCues,
      vigilar: widget.vigilar,
      reloj: widget.reloj,
    )..addListener(_alMesa);
    _avisos = mesa.avisos.stream.listen(s.avisar);
    final a = _analizador = AnalizadorRitmo(s.coleccion);
    unawaited(a.cargar().catchError((_) {}));
    unawaited(_leerCues());
    // los platos suenan solos: lo que sonaba en el reproductor se pausa
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        if (s.reproductor.estado == EstadoRepro.sonando) await s.reproductor.pausar();
      } catch (_) {}
    });
  }

  @override
  void dispose() {
    _relojGrabar?.cancel();
    unawaited(_avisos?.cancel());
    _mesa?.removeListener(_alMesa);
    _mesa?.dispose();
    _cuadro.dispose();
    super.dispose();
  }

  void _alMesa() {
    if (!mounted) return;
    final suena = _mesa!.platos.any((p) => p.sonando);
    if (suena && !_cuadro.isAnimating) {
      unawaited(_cuadro.repeat());
    } else if (!suena && _cuadro.isAnimating) {
      _cuadro.stop();
    }
    setState(() {});
  }

  // ------------------------------------------------------------ puntos CUE guardados

  Future<void> _leerCues() async {
    try {
      final d = await Caudal.leer(context).coleccion.estado('platos_cues');
      if (d is Map) _cuesGuardados = Map<String, Object?>.from(d);
    } catch (_) {}
  }

  void _guardarCues(String clave, double cue, List<double?> cues) {
    if (clave.isEmpty || !mounted) return;
    _cuesGuardados[clave] = {'cue': cue, 'cues': cues};
    while (_cuesGuardados.length > 400) {
      _cuesGuardados.remove(_cuesGuardados.keys.first);
    }
    unawaited(Caudal.leer(context).coleccion.guardarEstado('platos_cues', _cuesGuardados).catchError((_) {}));
  }

  (double?, List<double?>?) _cuesDe(String clave) {
    final d = _cuesGuardados[clave];
    if (d is! Map) return (null, null);
    final c = d['cue'] is num ? (d['cue'] as num).toDouble() : null;
    final l = d['cues'] is List ? [for (final x in d['cues'] as List) x is num ? x.toDouble() : null] : null;
    return (c, l);
  }

  // ------------------------------------------------------------ cargar una canción

  Future<String?> _origen(Json p) async {
    if (widget.origenDe != null) return widget.origenDe!(p);
    final s = Caudal.leer(context);
    try {
      final archivo = p['archivo'];
      if (archivo is String && archivo.isNotEmpty && s.coleccion.estaDescargada(p)) return archivo;
      final copia = s.coleccion.copiaLocal('${p['video_id'] ?? ''}')?['archivo'];
      if (copia is String && copia.isNotEmpty) return copia;
      final directa = '${p['url_directa'] ?? ''}';
      final vid = '${p['video_id'] ?? ''}';
      if (vid.isEmpty) return directa.startsWith('http') ? directa : null;
      final f = await s.streams.resolver(vid, video: false, calidad: s.ajustes.texto('calidad_audio'))
          .timeout(const Duration(seconds: 25));
      return f.url.startsWith('http') || f.local ? f.url : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _cargarEn(String id) async {
    final mesa = _mesa!;
    final p = mesa.plato(id);
    final s = Caudal.leer(context);
    if (p.sonando && mesa.ganancia(p) > 0.05) {
      final si = await confirmar(context, 'El plato ${id.toUpperCase()} está sonando',
          'Se oye en la mezcla. Si cargas otra canción, esta se corta.', si: 'Cargar otra');
      if (!si || !mounted) return;
    }
    final pista = await showModalBottomSheet<Json>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: C.panel,
      builder: (_) => _HojaElegirPlato(plato: id, buscar: widget.buscar),
    );
    if (pista == null || !mounted) return;
    final origen = await _origen(pista);
    if (!mounted) return;
    if (origen == null) {
      s.avisar('No se puede abrir «${pista['titulo'] ?? 'esa canción'}»: no está en el teléfono y no hay conexión.');
      return;
    }
    final clave = '${pista['clave'] ?? ''}';
    final ritmo = _analizador?.de(clave);
    final (cue, cues) = _cuesDe(clave);
    setState(() => _onda[id] = null);
    final ok = await mesa.cargar(id, pista, origen, ritmo: ritmo, cue: cue, cues: cues);
    if (!ok || !mounted) return;
    unawaited((widget.cargarOnda ?? ondaPlatoDe)(origen).then((o) {
      if (mounted && mesa.plato(id).clave == clave) setState(() => _onda[id] = o);
    }).catchError((_) {}));
    if (ritmo == null || ritmo.necesitaAnalisis) unawaited(_analizar(id, clave, origen, pista));
  }

  Future<void> _analizar(String id, String clave, String origen, Json pista) async {
    final a = _analizador;
    if (a == null) return;
    setState(() => _analizando[id] = true);
    AnalisisRitmo? r;
    try {
      r = await a.analizar(clave, origen, duracion: ((pista['duracion'] as num?) ?? 0).toDouble());
    } catch (_) {}
    if (!mounted) return;
    setState(() => _analizando[id] = false);
    final mesa = _mesa!;
    if (mesa.plato(id).clave != clave) return;
    mesa.ponerRitmo(id, r);
    if (r == null || !r.valido) {
      Caudal.leer(context).avisar('No se pudo saber el ritmo de «${pista['titulo'] ?? ''}»: suena, pero sin SYNC ni bucles por pulsos.');
    }
  }

  // ------------------------------------------------------------ grabar

  void _alternarGrabar() {
    final mesa = _mesa!;
    if (!mesa.grabando) {
      if (!mesa.platos.any((p) => p.cargado)) {
        Caudal.leer(context).avisar('Carga al menos una canción para grabar el set.');
        return;
      }
      mesa.empezarGrabacion();
      HapticFeedback.mediumImpact();
      _relojGrabar = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
      return;
    }
    _relojGrabar?.cancel();
    final set = mesa.pararGrabacion();
    HapticFeedback.mediumImpact();
    if (set == null) return;
    if (set.duracion < 3 || capitulosDe(set).isEmpty) {
      Caudal.leer(context).avisar('No se grabó nada que suene: pon a sonar un plato con volumen mientras grabas.');
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: C.panel,
      builder: (_) => _HojaSet(set: set, origenDe: _origen),
    );
  }

  void _ayuda() => showModalBottomSheet<void>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        backgroundColor: C.panel,
        builder: (_) => const _HojaAyuda(),
      );

  // ------------------------------------------------------------ pantalla

  @override
  Widget build(BuildContext context) {
    if (_web) {
      return _aviso(Icons.phone_android_rounded, 'Los Platos son para la app',
          'Mezclar a mano con dos platos necesita el motor de sonido de la app del teléfono (o Caudal para PC). '
          'Desde el navegador puedes usar el Mezclador automático.');
    }
    if (_sinMpv) {
      return _aviso(Icons.settings_suggest_rounded, 'Los Platos necesitan el motor de Caudal',
          'En este teléfono la música suena con el motor del sistema, que no puede llevar dos platos ni ecualizador. '
          'Ve a Ajustes › Motor de sonido, elige «Caudal» y vuelve a abrir los Platos.');
    }
    final mesa = _mesa!;
    return Scaffold(
      backgroundColor: C.fondo,
      appBar: AppBar(
        backgroundColor: C.fondo,
        title: const Text('Platos'),
        actions: [
          _BotonGrabar(grabando: mesa.grabando, segundos: mesa.segundosGrabados, alPulsar: _alternarGrabar),
          IconButton(tooltip: 'Cómo se usa', icon: const Icon(Icons.help_outline_rounded), onPressed: _ayuda),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(builder: (context, c) {
          final horizontal = c.maxWidth > c.maxHeight && c.maxWidth >= 600;
          return horizontal ? _horizontal(mesa, c) : _vertical(mesa, c);
        }),
      ),
    );
  }

  Widget _aviso(IconData icono, String titulo, String texto) => Scaffold(
        appBar: AppBar(title: const Text('Platos')),
        body: Vacio(icono: icono, titulo: titulo, texto: texto),
      );

  _PanelPlato _panel(MesaPlatos mesa, String id, {required bool compacto}) => _PanelPlato(
        mesa: mesa,
        plato: mesa.plato(id),
        onda: _onda[id],
        analizando: _analizando[id]!,
        pestana: _pestana[id]!,
        zoom: _zoom[id]!,
        cuadro: _cuadro,
        compacto: compacto,
        alCargar: () => _cargarEn(id),
        alPestana: (i) => setState(() => _pestana[id] = i),
        alZoom: () => setState(() => _zoom[id] = switch (_zoom[id]!) { 6.0 => 12.0, 12.0 => 3.0, _ => 6.0 }),
      );

  Widget _vertical(MesaPlatos mesa, BoxConstraints c) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
        child: Column(children: [
          _panel(mesa, 'a', compacto: true),
          const SizedBox(height: 6),
          _Mezcla(mesa: mesa),
          const SizedBox(height: 6),
          _panel(mesa, 'b', compacto: true),
        ]),
      );

  Widget _horizontal(MesaPlatos mesa, BoxConstraints c) => Padding(
        padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(child: _panel(mesa, 'a', compacto: false)),
          const SizedBox(width: 6),
          SizedBox(width: 252, child: Center(child: SingleChildScrollView(child: _Mezcla(mesa: mesa)))),
          const SizedBox(width: 6),
          Expanded(child: _panel(mesa, 'b', compacto: false)),
        ]),
      );
}

// ================================================================== grabar (botón de la barra)

class _BotonGrabar extends StatelessWidget {
  const _BotonGrabar({required this.grabando, required this.segundos, required this.alPulsar});
  final bool grabando;
  final double segundos;
  final VoidCallback alPulsar;

  @override
  Widget build(BuildContext context) {
    final t = segundos.floor();
    final texto = '${(t ~/ 60).toString().padLeft(2, '0')}:${(t % 60).toString().padLeft(2, '0')}';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Tooltip(
        message: grabando ? 'Terminar la grabación' : 'Grabar el set',
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: alPulsar,
          child: Container(
            height: 44,
            constraints: const BoxConstraints(minWidth: 44),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              color: grabando ? C.error.withValues(alpha: 0.18) : Colors.transparent,
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(grabando ? Icons.stop_circle_rounded : Icons.fiber_manual_record_rounded,
                  color: grabando ? C.error : C.texto2, size: 22),
              if (grabando) ...[
                const SizedBox(width: 6),
                Text(texto, style: const TextStyle(fontWeight: FontWeight.w800, fontFeatures: [FontFeature.tabularFigures()])),
              ] else ...[
                const SizedBox(width: 4),
                const Text('Grabar', style: TextStyle(fontWeight: FontWeight.w700, color: C.texto2)),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

// ================================================================== un plato

class _PanelPlato extends StatelessWidget {
  const _PanelPlato({
    required this.mesa,
    required this.plato,
    required this.onda,
    required this.analizando,
    required this.pestana,
    required this.zoom,
    required this.cuadro,
    required this.compacto,
    required this.alCargar,
    required this.alPestana,
    required this.alZoom,
  });

  final MesaPlatos mesa;
  final Plato plato;
  final OndaPlato? onda;
  final bool analizando;
  final int pestana;
  final double zoom;
  final Listenable cuadro;
  final bool compacto;
  final VoidCallback alCargar;
  final ValueChanged<int> alPestana;
  final VoidCallback alZoom;

  @override
  Widget build(BuildContext context) {
    final color = _colorPlato(plato.id);
    final ondaZoom = _OndaZoom(mesa: mesa, plato: plato, onda: onda, zoom: zoom, cuadro: cuadro, alZoom: alZoom);
    final transporte = _Transporte(mesa: mesa, plato: plato);
    final pestanas = _Pestanas(plato: plato.id, actual: pestana, alElegir: alPestana);
    final contenido = SizedBox(height: 50, child: _ContenidoPestana(mesa: mesa, plato: plato, pestana: pestana));
    return Material(
      color: C.superficie,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: plato.sonando ? color.withValues(alpha: 0.55) : C.borde),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
        child: Column(mainAxisSize: compacto ? MainAxisSize.min : MainAxisSize.max, children: [
          _Cabecera(mesa: mesa, plato: plato, analizando: analizando, alCargar: alCargar),
          const SizedBox(height: 4),
          if (compacto) SizedBox(height: 52, child: ondaZoom) else Expanded(child: ondaZoom),
          const SizedBox(height: 3),
          SizedBox(height: 14, child: _OndaGeneral(mesa: mesa, plato: plato, onda: onda, cuadro: cuadro)),
          const SizedBox(height: 4),
          if (compacto)
            SizedBox(height: 48, child: Row(children: [Expanded(child: transporte), const SizedBox(width: 4), pestanas]))
          else ...[
            SizedBox(height: 48, child: transporte),
            const SizedBox(height: 4),
            SizedBox(height: 44, child: Center(child: pestanas)),
          ],
          const SizedBox(height: 4),
          contenido,
        ]),
      ),
    );
  }
}

class _Cabecera extends StatelessWidget {
  const _Cabecera({required this.mesa, required this.plato, required this.analizando, required this.alCargar});
  final MesaPlatos mesa;
  final Plato plato;
  final bool analizando;
  final VoidCallback alCargar;

  @override
  Widget build(BuildContext context) {
    final color = _colorPlato(plato.id);
    final p = plato.pista;
    final r = plato.ritmo;
    final bpm = r != null && r.valido ? plato.bpmOido : 0.0;
    final camelot = r?.camelotFiable ?? '';
    final estado = plato.cargando
        ? 'Abriendo…'
        : analizando
            ? 'Analizando el ritmo…'
            : p == null
                ? 'Toca para cargar una canción'
                : plato.artista;
    return SizedBox(
      height: 44,
      child: Row(children: [
        Semantics(
          button: true,
          label: 'Cargar una canción en el plato ${plato.id.toUpperCase()}',
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: alCargar,
            child: SizedBox(
              width: 44,
              height: 44,
              child: p != null && '${p['miniatura'] ?? ''}'.isNotEmpty
                  ? Stack(fit: StackFit.expand, children: [
                      Portada(url: '${p['miniatura']}', lado: 44, radio: 10),
                      Align(
                        alignment: Alignment.topLeft,
                        child: _Letra(plato.id, color),
                      ),
                    ])
                  : Container(
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: plato.cargando
                          ? Padding(
                              padding: const EdgeInsets.all(12),
                              child: CircularProgressIndicator(strokeWidth: 2, color: color))
                          : Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                              Text(plato.id.toUpperCase(),
                                  style: TextStyle(color: color, fontWeight: FontWeight.w900, fontSize: 14, height: 1)),
                              Icon(Icons.add_rounded, color: color, size: 18),
                            ]),
                    ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: InkWell(
            onTap: alCargar,
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(p == null ? 'Plato ${plato.id.toUpperCase()}' : plato.titulo,
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, height: 1.2)),
              Text(estado, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: analizando ? color : C.texto2, height: 1.25)),
            ]),
          ),
        ),
        const SizedBox(width: 6),
        Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(bpm > 0 ? bpm.toStringAsFixed(1) : '— BPM',
              style: TextStyle(fontSize: bpm > 0 ? 16 : 12.5, fontWeight: FontWeight.w900, height: 1.1,
                  color: plato.sync ? color : C.texto, fontFeatures: const [FontFeature.tabularFigures()])),
          Text([if (camelot.isNotEmpty) camelot, textoPitch(plato.velocidadBase)].join(' · '),
              style: const TextStyle(fontSize: 11, color: C.texto2, height: 1.25, fontFeatures: [FontFeature.tabularFigures()])),
        ]),
      ]),
    );
  }
}

class _Letra extends StatelessWidget {
  const _Letra(this.id, this.color);
  final String id;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.all(2),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(5)),
        child: Text(id.toUpperCase(),
            style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: C.acentoTexto, height: 1.3)),
      );
}

// ------------------------------------------------------------ ondas

class _OndaZoom extends StatefulWidget {
  const _OndaZoom({required this.mesa, required this.plato, required this.onda, required this.zoom,
      required this.cuadro, required this.alZoom});
  final MesaPlatos mesa;
  final Plato plato;
  final OndaPlato? onda;
  final double zoom;
  final Listenable cuadro;
  final VoidCallback alZoom;

  @override
  State<_OndaZoom> createState() => _OndaZoomState();
}

class _OndaZoomState extends State<_OndaZoom> {
  double _ancho = 1;
  double? _ultimoX;
  int? _ultimoT;

  /// Arrastrar la onda: sonando empuja (más rápido/lento según lo rápido que se mueva el dedo, como tocar
  /// el borde de un plato); en pausa mueve la canción.
  void _mover(DragUpdateDetails d) {
    final p = widget.plato;
    if (!p.cargado) return;
    final segundosPorPx = widget.zoom / _ancho;
    if (p.sonando) {
      final ahora = DateTime.now().microsecondsSinceEpoch;
      final dt = _ultimoT == null ? 0.016 : max(0.004, (ahora - _ultimoT!) / 1e6);
      _ultimoT = ahora;
      // arrastrar hacia la izquierda adelanta (la onda corre hacia la izquierda)
      final vel = -d.delta.dx * segundosPorPx / dt;
      unawaited(widget.mesa.empujar(p.id, 1 + (vel * 0.6).clamp(-0.12, 0.12)));
    } else {
      unawaited(widget.mesa.arrastrar(p.id, -d.delta.dx * segundosPorPx));
    }
    _ultimoX = d.localPosition.dx;
  }

  void _soltar() {
    _ultimoX = null;
    _ultimoT = null;
    if (widget.plato.empuje != 1) unawaited(widget.mesa.empujar(widget.plato.id, 1));
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.plato;
    return Semantics(
      label: 'Onda del plato ${p.id.toUpperCase()}. Arrastra para empujar o mover; toca dos veces para cambiar el zoom.',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (_) => HapticFeedback.selectionClick(),
        onHorizontalDragUpdate: _mover,
        onHorizontalDragEnd: (_) => _soltar(),
        onHorizontalDragCancel: _soltar,
        onDoubleTap: widget.alZoom,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: LayoutBuilder(builder: (context, c) {
            _ancho = max(1.0, c.maxWidth);
            return CustomPaint(
              size: Size(c.maxWidth, c.maxHeight),
              painter: _PintorOndaZoom(widget.mesa, p, widget.onda, widget.zoom, widget.cuadro, _ultimoX != null),
            );
          }),
        ),
      ),
    );
  }
}

class _PintorOndaZoom extends CustomPainter {
  _PintorOndaZoom(this.mesa, this.plato, this.onda, this.zoom, Listenable cuadro, this.tocando) : super(repaint: cuadro);
  final MesaPlatos mesa;
  final Plato plato;
  final OndaPlato? onda;
  final double zoom;
  final bool tocando;

  @override
  void paint(Canvas c, Size s) {
    final color = _colorPlato(plato.id);
    c.drawRect(Offset.zero & s, Paint()..color = C.superficie2);
    if (!plato.cargado) {
      final l = Paint()..color = C.borde;
      c.drawLine(Offset(0, s.height / 2), Offset(s.width, s.height / 2), l);
      return;
    }
    final pos = mesa.posicion(plato);
    final desde = pos - zoom / 2;
    double x(double t) => (t - desde) / zoom * s.width;
    final medio = s.height / 2;

    // bucle
    final bu = plato.bucle;
    if (bu != null) {
      c.drawRect(Rect.fromLTRB(x(bu.$1), 0, x(bu.$2), s.height), Paint()..color = color.withValues(alpha: 0.16));
    }
    // pulsos, compases y frases
    final r = plato.rejilla;
    if (r.valida) {
      final fino = Paint()..color = Colors.white.withValues(alpha: 0.10)..strokeWidth = 1;
      final compas = Paint()..color = Colors.white.withValues(alpha: 0.32)..strokeWidth = 1.5;
      for (final (i, t) in r.pulsosEntre(desde, desde + zoom)) {
        final xx = x(t);
        c.drawLine(Offset(xx, 0), Offset(xx, s.height), r.esInicioDeCompas(i) ? compas : fino);
      }
      final frase = Paint()..color = color;
      for (final f in r.frases) {
        if (f < desde || f > desde + zoom) continue;
        final xx = x(f);
        c.drawPath(Path()..moveTo(xx - 5, 0)..lineTo(xx + 5, 0)..lineTo(xx, 7)..close(), frase);
      }
    }
    // la onda por bandas: graves debajo, luego medios y agudos encima
    final o = onda;
    if (o != null && o.columnas > 0) {
      const paso = 2.0;
      final pg = Paint()..color = _colorGraves.withValues(alpha: 0.9);
      final pm = Paint()..color = _colorMedios.withValues(alpha: 0.85);
      final pa = Paint()..color = _colorAgudos.withValues(alpha: 0.9);
      final h = medio - 2;
      for (var px = 0.0; px < s.width; px += paso) {
        final t0 = desde + px / s.width * zoom, t1 = desde + (px + paso) / s.width * zoom;
        if (t1 < 0 || t0 > o.duracion) continue;
        final (g, m, a) = o.entre(t0, t1);
        final rg = Rect.fromLTRB(px, medio - g * h, px + paso - 0.5, medio + g * h);
        c.drawRect(rg, pg);
        c.drawRect(Rect.fromLTRB(px, medio - m * h * 0.8, px + paso - 0.5, medio + m * h * 0.8), pm);
        c.drawRect(Rect.fromLTRB(px, medio - a * h * 0.55, px + paso - 0.5, medio + a * h * 0.55), pa);
      }
    } else {
      final l = Paint()..color = C.texto3..strokeWidth = 1;
      c.drawLine(Offset(max(0.0, x(0)), medio), Offset(min(s.width, x(plato.duracion > 0 ? plato.duracion : pos + zoom)), medio), l);
    }
    // inicio y fin de la canción
    final borde = Paint()..color = Colors.black.withValues(alpha: 0.55);
    if (x(0) > 0) c.drawRect(Rect.fromLTRB(0, 0, x(0), s.height), borde);
    if (plato.duracion > 0 && x(plato.duracion) < s.width) {
      c.drawRect(Rect.fromLTRB(x(plato.duracion), 0, s.width, s.height), borde);
    }
    // CUE y puntos rápidos
    final cx = x(plato.cue);
    c.drawPath(Path()..moveTo(cx - 6, s.height)..lineTo(cx + 6, s.height)..lineTo(cx, s.height - 8)..close(),
        Paint()..color = _colorCue);
    for (var i = 0; i < cuantosCues; i++) {
      final q = plato.cues[i];
      if (q == null) continue;
      final qx = x(q);
      c.drawRect(Rect.fromLTWH(qx, s.height - 14, 3, 14), Paint()..color = _coloresCues[i]);
    }
    // la aguja
    c.drawRect(Rect.fromLTWH(s.width / 2 - 1, 0, 2, s.height),
        Paint()..color = tocando ? color : Colors.white);
  }

  @override
  bool shouldRepaint(_PintorOndaZoom o) => true;
}

class _OndaGeneral extends StatelessWidget {
  const _OndaGeneral({required this.mesa, required this.plato, required this.onda, required this.cuadro});
  final MesaPlatos mesa;
  final Plato plato;
  final OndaPlato? onda;
  final Listenable cuadro;

  @override
  Widget build(BuildContext context) {
    final general = OndaPlato.deBandas(plato.ritmo?.bandas ?? const BandasEnergia.vacias(), plato.duracion) ?? onda;
    return LayoutBuilder(builder: (context, c) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          // en pausa, tocar la onda entera lleva a ese punto (sonando no: descuadraría la mezcla)
          onTapUp: (d) {
            if (!plato.cargado || plato.duracion <= 0) return;
            if (plato.sonando) {
              Caudal.leer(context).avisar('Pausa el plato para saltar a otro punto (o usa los puntos rápidos).');
              return;
            }
            unawaited(mesa.irA(plato.id, d.localPosition.dx / c.maxWidth * plato.duracion));
          },
          child: CustomPaint(size: Size(c.maxWidth, c.maxHeight), painter: _PintorOndaGeneral(mesa, plato, general, cuadro)),
        ));
  }
}

class _PintorOndaGeneral extends CustomPainter {
  _PintorOndaGeneral(this.mesa, this.plato, this.onda, Listenable cuadro) : super(repaint: cuadro);
  final MesaPlatos mesa;
  final Plato plato;
  final OndaPlato? onda;

  @override
  void paint(Canvas c, Size s) {
    final dur = plato.duracion;
    c.drawRRect(RRect.fromRectAndRadius(Offset.zero & s, const Radius.circular(4)), Paint()..color = C.superficie2);
    if (!plato.cargado || dur <= 0) return;
    final o = onda;
    final pos = mesa.posicion(plato);
    final xPos = pos / dur * s.width;
    if (o != null && o.columnas > 0) {
      const paso = 2.0;
      for (var px = 0.0; px < s.width; px += paso) {
        final (g, m, a) = o.entre(px / s.width * dur, (px + paso) / s.width * dur);
        final alfa = px < xPos ? 0.4 : 0.95;
        final b = s.height;
        c.drawRect(Rect.fromLTRB(px, b - g * b, px + paso - 0.5, b), Paint()..color = _colorGraves.withValues(alpha: alfa * 0.9));
        c.drawRect(Rect.fromLTRB(px, b - m * b * 0.75, px + paso - 0.5, b), Paint()..color = _colorMedios.withValues(alpha: alfa * 0.8));
        c.drawRect(Rect.fromLTRB(px, b - a * b * 0.5, px + paso - 0.5, b), Paint()..color = _colorAgudos.withValues(alpha: alfa * 0.8));
      }
    } else {
      c.drawRect(Rect.fromLTRB(0, s.height / 2 - 1, xPos, s.height / 2 + 1), Paint()..color = _colorPlato(plato.id));
    }
    final bu = plato.bucle;
    if (bu != null) {
      c.drawRect(Rect.fromLTRB(bu.$1 / dur * s.width, 0, max(bu.$1 / dur * s.width + 2, bu.$2 / dur * s.width), s.height),
          Paint()..color = _colorPlato(plato.id).withValues(alpha: 0.35));
    }
    for (var i = 0; i < cuantosCues; i++) {
      final q = plato.cues[i];
      if (q != null) c.drawRect(Rect.fromLTWH(q / dur * s.width, 0, 2, s.height), Paint()..color = _coloresCues[i]);
    }
    c.drawRect(Rect.fromLTWH(plato.cue / dur * s.width - 1, 0, 2, s.height), Paint()..color = _colorCue);
    c.drawRect(Rect.fromLTWH(xPos - 1, 0, 2, s.height), Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_PintorOndaGeneral o) => true;
}

// ------------------------------------------------------------ CUE, play y SYNC

class _Transporte extends StatelessWidget {
  const _Transporte({required this.mesa, required this.plato});
  final MesaPlatos mesa;
  final Plato plato;

  @override
  Widget build(BuildContext context) {
    final color = _colorPlato(plato.id);
    final listo = plato.cargado && !plato.cargando;
    return Row(children: [
      Expanded(
        child: Semantics(
          button: true,
          label: 'CUE del plato ${plato.id.toUpperCase()}',
          child: Listener(
            onPointerDown: listo
                ? (_) {
                    HapticFeedback.lightImpact();
                    unawaited(mesa.pulsarCue(plato.id));
                  }
                : null,
            onPointerUp: listo ? (_) => unawaited(mesa.soltarCue(plato.id)) : null,
            onPointerCancel: listo ? (_) => unawaited(mesa.soltarCue(plato.id)) : null,
            child: _Caja(
              activo: false,
              color: _colorCue,
              habilitado: listo,
              child: const Text('CUE', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13.5, color: _colorCue)),
            ),
          ),
        ),
      ),
      const SizedBox(width: 4),
      Expanded(
        child: _Pad(
          etiqueta: plato.sonando ? 'Pausa' : 'Play',
          semantica: '${plato.sonando ? 'Pausar' : 'Reproducir'} el plato ${plato.id.toUpperCase()}',
          activo: plato.sonando,
          color: color,
          habilitado: listo,
          alTocar: () => mesa.alternarPlay(plato.id),
          child: Icon(plato.sonando ? Icons.pause_rounded : Icons.play_arrow_rounded,
              color: plato.sonando ? C.acentoTexto : color, size: 26),
        ),
      ),
      const SizedBox(width: 4),
      Expanded(
        child: _Pad(
          etiqueta: 'SYNC',
          semantica: 'SYNC del plato ${plato.id.toUpperCase()}: iguala tempo y fase con el otro plato',
          activo: plato.sync,
          color: color,
          habilitado: listo,
          alTocar: () => mesa.alternarSync(plato.id),
        ),
      ),
    ]);
  }
}

/// Las pestañas de cada plato: Tempo, Bucle, Puntos y Efectos.
class _Pestanas extends StatelessWidget {
  const _Pestanas({required this.plato, required this.actual, required this.alElegir});
  final String plato;
  final int actual;
  final ValueChanged<int> alElegir;

  static const _items = [
    (Icons.speed_rounded, 'Tempo'),
    (Icons.all_inclusive_rounded, 'Bucle'),
    (Icons.flag_rounded, 'Puntos'),
    (Icons.auto_awesome_rounded, 'Efectos'),
  ];

  @override
  Widget build(BuildContext context) {
    final color = _colorPlato(plato);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      for (final (i, (icono, nombre)) in _items.indexed)
        Tooltip(
          message: nombre,
          child: Semantics(
            selected: i == actual,
            button: true,
            label: '$nombre del plato ${plato.toUpperCase()}',
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => alElegir(i),
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: i == actual ? color.withValues(alpha: 0.16) : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icono, size: 20, color: i == actual ? color : C.texto3),
              ),
            ),
          ),
        ),
    ]);
  }
}

class _ContenidoPestana extends StatelessWidget {
  const _ContenidoPestana({required this.mesa, required this.plato, required this.pestana});
  final MesaPlatos mesa;
  final Plato plato;
  final int pestana;

  @override
  Widget build(BuildContext context) {
    final color = _colorPlato(plato.id);
    final id = plato.id;
    switch (pestana) {
      case 0:
        return Row(children: [
          _Pad(
            ancho: 52,
            etiqueta: '±${(plato.rango * 100).round()}',
            semantica: 'Rango del tempo: más o menos ${(plato.rango * 100).round()} por ciento',
            activo: false,
            color: color,
            alTocar: () => mesa.ponerRango(id, plato.rango == rangosPitch.first ? rangosPitch.last : rangosPitch.first),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                activeTrackColor: color, thumbColor: color, inactiveTrackColor: C.superficie3,
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 20)),
              child: Semantics(
                label: 'Tempo del plato ${id.toUpperCase()}',
                child: GestureDetector(
                  onDoubleTap: () => mesa.ponerPitch(id, 0),
                  child: Slider(
                    value: plato.pitch.clamp(-plato.rango, plato.rango),
                    min: -plato.rango,
                    max: plato.rango,
                    onChanged: plato.cargado ? (v) => mesa.ponerPitch(id, v) : null,
                  ),
                ),
              ),
            ),
          ),
          _Pad(
            ancho: 52,
            etiqueta: 'Tono',
            semantica: mesa.puedeTonoFijo
                ? 'Tono fijo ${plato.tonoFijo ? 'encendido' : 'apagado'}: al cambiar el tempo el tono no cambia'
                : 'Tono fijo no disponible en este teléfono',
            activo: plato.tonoFijo && mesa.puedeTonoFijo,
            color: color,
            habilitado: mesa.puedeTonoFijo,
            alTocar: () => mesa.alternarTonoFijo(id),
            child: Icon(Icons.lock_rounded, size: 18,
                color: plato.tonoFijo && mesa.puedeTonoFijo ? C.acentoTexto : C.texto2),
          ),
        ]);
      case 1:
        return Row(children: [
          _Pad(
            ancho: 46,
            etiqueta: '½',
            semantica: 'Bucle a la mitad',
            activo: false,
            color: color,
            alTocar: () {
              HapticFeedback.selectionClick();
              return mesa.largoBucle(id, doble: false);
            },
          ),
          SizedBox(
            width: 56,
            child: Center(
              child: Text('${plato.pulsosBucle} ${plato.pulsosBucle == 1 ? 'pulso' : 'pulsos'}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, height: 1.15)),
            ),
          ),
          _Pad(
            ancho: 46,
            etiqueta: '×2',
            semantica: 'Bucle al doble',
            activo: false,
            color: color,
            alTocar: () {
              HapticFeedback.selectionClick();
              return mesa.largoBucle(id, doble: true);
            },
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _Pad(
              etiqueta: plato.bucle != null ? 'Salir' : 'Bucle',
              semantica: plato.bucle != null ? 'Salir del bucle' : 'Poner un bucle de ${plato.pulsosBucle} pulsos',
              activo: plato.bucle != null,
              color: color,
              habilitado: plato.cargado,
              alTocar: () {
                HapticFeedback.mediumImpact();
                return mesa.alternarBucle(id);
              },
            ),
          ),
        ]);
      case 2:
        return Row(children: [
          for (var i = 0; i < cuantosCues; i++) ...[
            if (i > 0) const SizedBox(width: 4),
            Expanded(
              child: _Pad(
                etiqueta: '${i + 1}',
                semantica: plato.cues[i] == null
                    ? 'Guardar el punto rápido ${i + 1} aquí'
                    : 'Ir al punto rápido ${i + 1}. Mantén pulsado para borrarlo',
                activo: plato.cues[i] != null,
                color: _coloresCues[i],
                habilitado: plato.cargado,
                alTocar: () {
                  HapticFeedback.lightImpact();
                  return mesa.tocarCue(id, i);
                },
                alMantener: plato.cues[i] == null
                    ? null
                    : () {
                        HapticFeedback.heavyImpact();
                        mesa.borrarCue(id, i);
                      },
              ),
            ),
          ],
        ]);
      default:
        return Row(children: [
          for (final (i, fx) in FxPlato.values.indexed) ...[
            if (i > 0) const SizedBox(width: 4),
            Expanded(child: _PadFx(mesa: mesa, plato: plato, fx: fx)),
          ],
        ]);
    }
  }
}

/// Un efecto: mantener = mientras se mantiene; un toque corto = queda puesto (fijo) hasta otro toque.
/// El freno se dispara con un toque.
class _PadFx extends StatefulWidget {
  const _PadFx({required this.mesa, required this.plato, required this.fx});
  final MesaPlatos mesa;
  final Plato plato;
  final FxPlato fx;

  @override
  State<_PadFx> createState() => _PadFxState();
}

class _PadFxState extends State<_PadFx> {
  DateTime? _desde;

  @override
  Widget build(BuildContext context) {
    final p = widget.plato, fx = widget.fx;
    final activo = p.fx.contains(fx);
    final fijo = p.fxFijos.contains(fx);
    final color = _colorPlato(p.id);
    return Semantics(
      button: true,
      toggled: activo,
      label: '${fx.nombre} en el plato ${p.id.toUpperCase()}${fx == FxPlato.freno ? '' : '. Toca para dejarlo puesto o mantén para usarlo un momento'}',
      child: Listener(
        onPointerDown: p.cargado
            ? (_) {
                HapticFeedback.lightImpact();
                if (activo && fijo) {
                  _desde = null;
                  unawaited(widget.mesa.ponerFx(p.id, fx, false));
                  return;
                }
                _desde = DateTime.now();
                unawaited(widget.mesa.ponerFx(p.id, fx, true));
              }
            : null,
        onPointerUp: (_) {
          final d = _desde;
          _desde = null;
          if (d == null || fx == FxPlato.freno) return;
          final corto = DateTime.now().difference(d) < const Duration(milliseconds: 300);
          unawaited(widget.mesa.ponerFx(p.id, fx, corto, fijo: corto));
        },
        onPointerCancel: (_) {
          if (_desde != null && fx != FxPlato.freno) unawaited(widget.mesa.ponerFx(p.id, fx, false));
          _desde = null;
        },
        child: _Caja(
          activo: activo,
          color: color,
          habilitado: p.cargado,
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(fx.nombre,
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: activo ? C.acentoTexto : C.texto)),
            ),
            if (fijo) Text('fijo', style: TextStyle(fontSize: 9.5, height: 1.1, color: activo ? C.acentoTexto : C.texto2)),
          ]),
        ),
      ),
    );
  }
}

/// Un botón grande de la mesa (≥ 44 dp de alto).
class _Pad extends StatelessWidget {
  const _Pad({
    required this.etiqueta,
    required this.semantica,
    required this.activo,
    required this.color,
    required this.alTocar,
    this.alMantener,
    this.child,
    this.habilitado = true,
    this.ancho,
  });

  final String etiqueta;
  final String semantica;
  final bool activo;
  final Color color;
  final FutureOr<void> Function() alTocar;
  final VoidCallback? alMantener;
  final Widget? child;
  final bool habilitado;
  final double? ancho;

  @override
  Widget build(BuildContext context) {
    final caja = Semantics(
      button: true,
      toggled: activo,
      enabled: habilitado,
      label: semantica,
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: habilitado ? () => alTocar() : null,
        onLongPress: habilitado ? alMantener : null,
        child: _Caja(
          activo: activo,
          color: color,
          habilitado: habilitado,
          // en platos angostos (horizontal en un teléfono) el texto se achica en vez de cortarse
          child: child ??
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(etiqueta,
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: activo ? C.acentoTexto : C.texto)),
              ),
        ),
      ),
    );
    return ancho == null ? caja : SizedBox(width: ancho, child: caja);
  }
}

class _Caja extends StatelessWidget {
  const _Caja({required this.activo, required this.color, required this.child, this.habilitado = true});
  final bool activo;
  final Color color;
  final Widget child;
  final bool habilitado;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
        duration: Mov.rapido,
        constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
          color: activo ? color : C.superficie2,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: activo ? color : C.borde),
        ),
        child: Opacity(opacity: habilitado ? 1 : 0.4, child: child),
      );
}

// ================================================================== la mesa de mezcla

class _Mezcla extends StatelessWidget {
  const _Mezcla({required this.mesa});
  final MesaPlatos mesa;

  @override
  Widget build(BuildContext context) {
    Widget lado(Plato p, {required bool espejo}) {
      final color = _colorPlato(p.id);
      final perillas = Column(mainAxisSize: MainAxisSize.min, children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          _Perilla(etiqueta: 'Graves', valor: p.eq.graves, color: color, plato: p.id,
              alCambiar: (v) => mesa.ponerEq(p.id, 'graves', v)),
          _Perilla(etiqueta: 'Medios', valor: p.eq.medios, color: color, plato: p.id,
              alCambiar: (v) => mesa.ponerEq(p.id, 'medios', v)),
        ]),
        Row(mainAxisSize: MainAxisSize.min, children: [
          _Perilla(etiqueta: 'Agudos', valor: p.eq.agudos, color: color, plato: p.id,
              alCambiar: (v) => mesa.ponerEq(p.id, 'agudos', v)),
          _Perilla(etiqueta: 'Filtro', valor: p.eq.filtro, color: color, plato: p.id, filtro: true,
              alCambiar: (v) => mesa.ponerEq(p.id, 'filtro', v)),
        ]),
      ]);
      final fader = _FaderCanal(valor: p.volumen, color: color, plato: p.id, nivel: () => mesa.ganancia(p),
          alCambiar: (v) => mesa.ponerVolumen(p.id, v));
      return Row(mainAxisSize: MainAxisSize.min, children: espejo ? [perillas, const SizedBox(width: 4), fader] : [fader, const SizedBox(width: 4), perillas]);
    }

    return Material(
      color: C.panel,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: C.borde)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 6, 6, 4),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (mesa.a.sinEq || mesa.b.sinEq)
            const Padding(
              padding: EdgeInsets.only(bottom: 4),
              child: Text('Este teléfono no aceptó el ecualizador: las perillas no cambian el sonido.',
                  textAlign: TextAlign.center, style: TextStyle(fontSize: 11.5, color: C.texto2)),
            ),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              lado(mesa.a, espejo: false),
              const SizedBox(width: 10),
              lado(mesa.b, espejo: true),
            ]),
          ),
          const SizedBox(height: 2),
          SizedBox(
            height: 44,
            child: Row(children: [
              _Pad(
                ancho: 70,
                etiqueta: mesa.curva.nombre,
                semantica: 'Curva del crossfader: ${mesa.curva.nombre}. Toca para cambiarla',
                activo: false,
                color: C.acento,
                alTocar: () => mesa.ponerCurva(CurvaCruce.values[(mesa.curva.index + 1) % CurvaCruce.values.length]),
              ),
              const SizedBox(width: 4),
              Text('A', style: TextStyle(fontWeight: FontWeight.w900, color: _colorPlato('a'))),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 6,
                    activeTrackColor: C.superficie3,
                    inactiveTrackColor: C.superficie3,
                    thumbColor: Colors.white,
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 11),
                    overlayShape: const RoundSliderOverlayShape(overlayRadius: 22),
                  ),
                  child: Semantics(
                    label: 'Crossfader: a la izquierda el plato A, a la derecha el B. Toca dos veces para centrarlo',
                    child: GestureDetector(
                      onDoubleTap: () => mesa.ponerCruce(0),
                      child: Slider(value: mesa.cruce, min: -1, max: 1, onChanged: mesa.ponerCruce),
                    ),
                  ),
                ),
              ),
              Text('B', style: TextStyle(fontWeight: FontWeight.w900, color: _colorPlato('b'))),
              const SizedBox(width: 6),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Una perilla del ecualizador: se gira arrastrando arriba o abajo; dos toques la dejan en el medio.
class _Perilla extends StatelessWidget {
  const _Perilla({required this.etiqueta, required this.valor, required this.color, required this.plato,
      required this.alCambiar, this.filtro = false});
  final String etiqueta;
  final double valor;
  final Color color;
  final String plato;
  final ValueChanged<double> alCambiar;
  final bool filtro;

  String get _texto {
    if (filtro) {
      if (valor.abs() < 0.02) return 'Filtro apagado';
      return valor < 0 ? 'Filtro paso bajo al ${(valor.abs() * 100).round()} %' : 'Filtro paso alto al ${(valor * 100).round()} %';
    }
    final db = dbPerilla(valor);
    return '$etiqueta ${db >= 0 ? '+' : '−'}${db.abs().toStringAsFixed(0)} dB';
  }

  @override
  Widget build(BuildContext context) => Semantics(
        slider: true,
        label: '$etiqueta del plato ${plato.toUpperCase()}',
        value: _texto,
        increasedValue: 'más',
        decreasedValue: 'menos',
        onIncrease: () => alCambiar((valor + 0.1).clamp(-1.0, 1.0)),
        onDecrease: () => alCambiar((valor - 0.1).clamp(-1.0, 1.0)),
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onVerticalDragUpdate: (d) => alCambiar((valor - d.delta.dy / 120).clamp(-1.0, 1.0)),
          onDoubleTap: () {
            HapticFeedback.selectionClick();
            alCambiar(0);
          },
          child: SizedBox(
            width: 48,
            height: 56,
            child: Column(children: [
              SizedBox(
                width: 40,
                height: 40,
                child: CustomPaint(painter: _PintorPerilla(valor, filtro ? (valor < 0 ? const Color(0xFF4DA3FF) : const Color(0xFFFFB020)) : color)),
              ),
              const SizedBox(height: 2),
              Text(etiqueta,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.visible,
                  style: const TextStyle(fontSize: 10.5, color: C.texto2, height: 1.1)),
            ]),
          ),
        ),
      );
}

class _PintorPerilla extends CustomPainter {
  _PintorPerilla(this.valor, this.color);
  final double valor;
  final Color color;

  @override
  void paint(Canvas c, Size s) {
    final centro = s.center(Offset.zero);
    final r = s.shortestSide / 2 - 3;
    c.drawCircle(centro, r, Paint()..color = C.superficie3);
    const total = 1.5 * pi;
    const inicio = pi * 0.75;
    final fondo = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..color = C.borde;
    final rect = Rect.fromCircle(center: centro, radius: r + 1);
    c.drawArc(rect, inicio, total, false, fondo);
    final arco = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..color = valor.abs() < 0.02 ? C.texto3 : color;
    const medio = inicio + total / 2;
    c.drawArc(rect, medio, valor * total / 2, false, arco);
    final ang = medio + valor * total / 2;
    c.drawLine(centro + Offset(cos(ang), sin(ang)) * (r * 0.25), centro + Offset(cos(ang), sin(ang)) * (r - 2),
        Paint()
          ..color = Colors.white
          ..strokeWidth = 2.5
          ..strokeCap = StrokeCap.round);
  }

  @override
  bool shouldRepaint(_PintorPerilla o) => o.valor != valor || o.color != color;
}

/// El fader de volumen de un canal (vertical), con el nivel que sale.
class _FaderCanal extends StatelessWidget {
  const _FaderCanal({required this.valor, required this.color, required this.plato, required this.nivel, required this.alCambiar});
  final double valor;
  final Color color;
  final String plato;
  final double Function() nivel;
  final ValueChanged<double> alCambiar;

  @override
  Widget build(BuildContext context) => Semantics(
        slider: true,
        label: 'Volumen del plato ${plato.toUpperCase()}',
        value: '${(valor * 100).round()} %',
        increasedValue: 'más',
        decreasedValue: 'menos',
        onIncrease: () => alCambiar((valor + 0.1).clamp(0.0, 1.0)),
        onDecrease: () => alCambiar((valor - 0.1).clamp(0.0, 1.0)),
        excludeSemantics: true,
        child: LayoutBuilder(builder: (context, c) {
          const alto = 112.0;
          void mover(double y) => alCambiar((1 - (y - 10) / (alto - 20)).clamp(0.0, 1.0));
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragUpdate: (d) => mover(d.localPosition.dy),
            onTapDown: (d) => mover(d.localPosition.dy),
            child: SizedBox(
              width: 44,
              height: alto,
              child: CustomPaint(painter: _PintorFader(valor, color, nivel())),
            ),
          );
        }),
      );
}

class _PintorFader extends CustomPainter {
  _PintorFader(this.valor, this.color, this.nivel);
  final double valor, nivel;
  final Color color;

  @override
  void paint(Canvas c, Size s) {
    final x = s.width / 2;
    final arriba = 10.0, abajo = s.height - 10;
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTRB(x - 3, arriba, x + 3, abajo), const Radius.circular(3)),
        Paint()..color = C.superficie3);
    // lo que sale (ganancia) junto a la guía
    final alto = (abajo - arriba) * (nivel / margenCanal).clamp(0.0, 1.0);
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTRB(x + 7, abajo - alto, x + 10, abajo), const Radius.circular(2)),
        Paint()..color = color.withValues(alpha: 0.7));
    final y = abajo - (abajo - arriba) * valor;
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(x, y), width: 30, height: 14), const Radius.circular(4)),
        Paint()..color = Colors.white);
    c.drawLine(Offset(x - 9, y), Offset(x + 9, y), Paint()..color = color..strokeWidth = 2);
  }

  @override
  bool shouldRepaint(_PintorFader o) => o.valor != valor || o.nivel != nivel || o.color != color;
}

// ================================================================== elegir canción

class _HojaElegirPlato extends StatefulWidget {
  const _HojaElegirPlato({required this.plato, this.buscar});
  final String plato;
  final Future<List<Json>> Function(String texto)? buscar;

  @override
  State<_HojaElegirPlato> createState() => _HojaElegirPlatoState();
}

class _HojaElegirPlatoState extends State<_HojaElegirPlato> {
  String _fuente = 'cola'; // cola | gusta | lista | buscar
  List<Json> _pistas = [];
  List<Json> _listas = [];
  bool _cargando = false;
  bool _hecho = false;
  final _campo = TextEditingController();
  Timer? _espera;
  int _vuelta = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_hecho) return;
    _hecho = true;
    _cambiar('cola');
  }

  @override
  void dispose() {
    _espera?.cancel();
    _campo.dispose();
    super.dispose();
  }

  Future<void> _cambiar(String f) async {
    final s = Caudal.leer(context);
    final v = ++_vuelta;
    setState(() {
      _fuente = f;
      _cargando = f != 'buscar';
      _pistas = [];
      _listas = [];
    });
    var p = <Json>[];
    try {
      switch (f) {
        case 'cola':
          final r = s.reproductor;
          final vistas = <String>{};
          for (final x in [if (r.actual != null) r.actual!, ...r.proximas, ...r.siguientesDeContexto]) {
            if ('${x['clave'] ?? ''}'.isNotEmpty && vistas.add('${x['clave']}')) p.add(x);
          }
        case 'gusta':
          p = await s.coleccion.listaMeGusta();
        case 'lista':
          _listas = await s.coleccion.listas();
        case 'buscar':
          if (_campo.text.trim().isNotEmpty) await _buscar(_campo.text);
          return;
      }
    } catch (_) {}
    if (!mounted || v != _vuelta) return;
    setState(() {
      _pistas = p;
      _cargando = false;
    });
  }

  Future<void> _abrirLista(Json l) async {
    final id = Servicios.idLista(l['id']);
    if (id == null) return;
    setState(() => _cargando = true);
    final p = await Caudal.leer(context).coleccion.pistasDeLista(id);
    if (!mounted) return;
    setState(() {
      _pistas = p;
      _listas = [];
      _cargando = false;
      _fuente = 'lista_abierta';
    });
  }

  Future<void> _buscar(String t) async {
    final texto = t.trim();
    final v = ++_vuelta;
    if (texto.isEmpty) {
      setState(() => _pistas = []);
      return;
    }
    setState(() => _cargando = true);
    List<Json> r = [];
    try {
      r = await (widget.buscar ?? (x) => Catalogo.buscar(x, filtro: 'canciones', limite: 25))(texto);
      r = [for (final x in r) if (x['tipo'] == 'pista' || x['clave'] != null) x];
    } catch (_) {
      if (mounted) Caudal.leer(context).avisar('No se pudo buscar: revisa la conexión.');
    }
    if (!mounted || v != _vuelta) return;
    setState(() {
      _pistas = r;
      _cargando = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final eligiendoLista = _fuente == 'lista' && _listas.isNotEmpty;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      maxChildSize: 0.95,
      builder: (_, scroll) => Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text('Cargar en el plato ${widget.plato.toUpperCase()}', style: estiloTituloSeccion),
          ),
        ),
        SizedBox(
          height: 50,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(children: [
            for (final (clave, texto) in const [('cola', 'Tu cola'), ('gusta', 'Tus me gusta'), ('lista', 'Tus listas'), ('buscar', 'Buscar')])
              Pildora(
                texto: texto,
                activa: _fuente == clave || (clave == 'lista' && _fuente == 'lista_abierta'),
                alPulsar: () => _cambiar(clave),
              ),
            ]),
          ),
        ),
        if (_fuente == 'buscar')
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: TextField(
              controller: _campo,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onSubmitted: _buscar,
              onChanged: (t) {
                _espera?.cancel();
                _espera = Timer(const Duration(milliseconds: 500), () => _buscar(t));
              },
              decoration: InputDecoration(
                hintText: 'Canción o artista',
                prefixIcon: const Icon(Icons.search_rounded),
                filled: true,
                fillColor: C.superficie2,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: BorderSide.none),
              ),
            ),
          ),
        Expanded(
          child: _cargando
              ? const Center(child: CircularProgressIndicator.adaptive())
              : eligiendoLista
                  ? ListView(controller: scroll, children: [
                      for (final l in _listas)
                        ListTile(
                          leading: const Icon(Icons.queue_music_rounded, color: C.texto2),
                          title: Text('${l['nombre']}'),
                          subtitle: Text('${l['n']} canciones', style: estiloSecundario),
                          onTap: () => _abrirLista(l),
                        ),
                    ])
                  : _pistas.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              switch (_fuente) {
                                'cola' => 'Tu cola está vacía. Elige de Tus me gusta, de una lista o busca.',
                                'gusta' => 'Aún no tienes canciones en Tus me gusta.',
                                'lista' => 'Aún no tienes listas.',
                                'buscar' => 'Escribe el nombre de una canción o de un artista.',
                                _ => 'Aquí no hay canciones.',
                              },
                              textAlign: TextAlign.center,
                              style: estiloSecundario,
                            ),
                          ),
                        )
                      : ListView.builder(
                          controller: scroll,
                          itemCount: _pistas.length,
                          itemBuilder: (_, i) {
                            final p = _pistas[i];
                            return ListTile(
                              minVerticalPadding: 8,
                              leading: Portada(url: '${p['miniatura'] ?? ''}', lado: 44, radio: 6),
                              title: Text('${p['titulo'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Text('${p['artista'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis,
                                  style: estiloSecundario),
                              trailing: Icon(Icons.download_for_offline_rounded,
                                  color: _colorPlato(widget.plato), semanticLabel: 'Cargar'),
                              onTap: () => Navigator.pop(context, p),
                            );
                          },
                        ),
        ),
      ]),
    );
  }
}

// ================================================================== el set grabado

class _HojaSet extends StatefulWidget {
  const _HojaSet({required this.set, required this.origenDe});
  final SetGrabado set;
  final OrigenDePista origenDe;

  @override
  State<_HojaSet> createState() => _HojaSetState();
}

class _HojaSetState extends State<_HojaSet> {
  FormatoSet _formato = FormatoSet.m4a;
  RenderSet? _render;
  double _avance = 0;
  String _fase = '';
  String? _archivo;
  String? _fallo;
  bool _subiendo = false;

  @override
  void dispose() {
    _render?.cancelar();
    super.dispose();
  }

  String get _nombreBase {
    final c = widget.set.creado;
    String d(int x) => x.toString().padLeft(2, '0');
    return 'Set Caudal ${c.year}-${d(c.month)}-${d(c.day)} ${d(c.hour)}-${d(c.minute)}';
  }

  Future<Map<int, String>> _origenes() async {
    final o = <int, String>{};
    final faltan = <String>[];
    for (final p in widget.set.pistas) {
      final x = await widget.origenDe(p.pista);
      if (x != null) {
        o[p.id] = x;
      } else {
        faltan.add(p.titulo);
      }
    }
    if (faltan.isNotEmpty && mounted) {
      Caudal.leer(context).avisar('No se pudo abrir «${faltan.first}»${faltan.length > 1 ? ' y ${faltan.length - 1} más' : ''}: en el archivo sonará en silencio.');
    }
    return o;
  }

  /// Renderiza el set; devuelve la ruta (o null si se canceló o falló, con el motivo en pantalla).
  Future<String?> _renderizar({required FormatoSet formato, int kbps = 192, String sufijo = ''}) async {
    final r = _render = RenderSet();
    setState(() {
      _avance = 0;
      _fase = 'Preparando…';
      _fallo = null;
    });
    Directory? tmp;
    try {
      final origenes = await _origenes();
      final docs = await getApplicationDocumentsDirectory();
      final carpeta = Directory('${docs.path}/Platos');
      await carpeta.create(recursive: true);
      tmp = await (await getTemporaryDirectory()).createTemp('set_');
      final salida = '${carpeta.path}/$_nombreBase$sufijo.${formato.extension}';
      // la línea de tiempo junto al audio: se puede volver a renderizar (o abrir en la PC)
      await File('${carpeta.path}/$_nombreBase.set_grabado.json').writeAsString(widget.set.aTexto());
      final plan = planRender(widget.set, origenes: origenes, carpeta: tmp.path, salida: salida, formato: formato,
          kbps: kbps, titulo: _nombreBase);
      await r.ejecutar(plan, avance: (f, fase) {
        if (mounted) {
          setState(() {
            _avance = f;
            _fase = fase;
          });
        }
      });
      return salida;
    } on RenderCancelado {
      return null;
    } catch (e) {
      if (mounted) {
        setState(() => _fallo = formato == FormatoSet.mp3
            ? 'No se pudo crear el MP3 en este teléfono. Prueba con M4A.'
            : 'No se pudo crear el archivo${e is RenderFallido ? ' (${e.fase.toLowerCase()})' : ''}. Revisa que haya espacio libre e inténtalo otra vez.');
      }
      return null;
    } finally {
      if (identical(_render, r)) _render = null;
      try {
        await tmp?.delete(recursive: true);
      } catch (_) {}
      if (mounted) setState(() {});
    }
  }

  Future<void> _crear() async {
    final f = await _renderizar(formato: _formato);
    if (f != null && mounted) setState(() => _archivo = f);
  }

  Future<void> _compartir() async {
    final f = _archivo;
    if (f == null) return;
    try {
      await SharePlus.instance.share(ShareParams(
        files: [XFile(f)],
        subject: _nombreBase,
        text: 'Mi set en Caudal\n${listaDeTemas(widget.set)}',
      ));
    } catch (_) {
      if (mounted) Caudal.leer(context).avisar('No se pudo abrir el menú de compartir.');
    }
  }

  Future<void> _comunidad() async {
    final s = Caudal.leer(context);
    final kbps = kbpsParaTope(widget.set.duracion, 15 * 1024 * 1024);
    if (kbps == null) {
      s.avisar('El set dura demasiado para la Comunidad (máximo 15 MB, unos 40 minutos). Compártelo con «Compartir».');
      return;
    }
    setState(() => _subiendo = true);
    // una copia que quepa en los 15 MB de la Comunidad
    final f = kbps >= 192 && _formato == FormatoSet.m4a && _archivo != null
        ? _archivo
        : await _renderizar(formato: FormatoSet.m4a, kbps: kbps, sufijo: ' (comunidad)');
    if (!mounted) return;
    setState(() => _subiendo = false);
    if (f == null) return;
    final bytes = await File(f).readAsBytes();
    if (!mounted) return;
    final cuenta = s.cuenta;
    await Navigator.of(context).push(MaterialPageRoute<bool>(
      builder: (_) => SubirMusicaPagina(
        audioInicial: AudioParaSubir(
          bytes: bytes,
          nombre: '$_nombreBase.m4a',
          extension: 'm4a',
          duracion: widget.set.duracion.round(),
          titulo: _nombreBase.replaceFirst('Set Caudal', 'Set'),
          artista: cuenta.nombre,
        ),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final caps = capitulosDe(widget.set);
    final t = widget.set.duracion.round();
    final duracion = '${t ~/ 60} min ${t % 60} s';
    final trabajando = _render != null;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Tu set', style: estiloTituloSeccion),
            const SizedBox(height: 4),
            Text('$duracion · ${caps.length} ${caps.length == 1 ? 'canción' : 'canciones'}', style: estiloSecundario),
            const SizedBox(height: 10),
            Flexible(
              child: ListView(shrinkWrap: true, children: [
                for (final c in caps)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(children: [
                      SizedBox(
                        width: 52,
                        child: Text(_reloj(c.inicio),
                            style: const TextStyle(color: C.texto2, fontFeatures: [FontFeature.tabularFigures()])),
                      ),
                      Expanded(child: Text(c.pista.nombre, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    ]),
                  ),
              ]),
            ),
            const SizedBox(height: 12),
            if (trabajando) ...[
              Text(_fase, maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
              const SizedBox(height: 6),
              LinearProgressIndicator(value: _avance, minHeight: 6, borderRadius: BorderRadius.circular(3)),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(onPressed: () => _render?.cancelar(), child: const Text('Cancelar')),
              ),
            ] else if (_archivo == null) ...[
              Row(children: [
                for (final f in FormatoSet.values)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Pildora(texto: f.nombre, activa: _formato == f, alPulsar: () => setState(() => _formato = f)),
                  ),
              ]),
              const SizedBox(height: 4),
              const Text('Caudal vuelve a tocar tu set sin conexión con lo que hiciste en los platos: puede tardar un poco.',
                  style: estiloDetalle),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: _crear,
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48), shape: const StadiumBorder()),
                icon: const Icon(Icons.library_music_rounded),
                label: const Text('Crear el archivo'),
              ),
            ] else ...[
              Text('Guardado en Platos: ${_archivo!.split(RegExp(r'[\\/]')).last}', style: estiloDetalle),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: _compartir,
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48), shape: const StadiumBorder()),
                icon: const Icon(Icons.share_rounded),
                label: const Text('Compartir'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _subiendo ? null : _comunidad,
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48), shape: const StadiumBorder()),
                icon: const Icon(Icons.groups_rounded),
                label: const Text('Compartir en Comunidad'),
              ),
            ],
            if (_fallo != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_fallo!, style: const TextStyle(color: C.error, fontSize: 13)),
              ),
          ]),
        ),
      ),
    );
  }

  static String _reloj(double s) {
    final t = s.round();
    return '${(t ~/ 60).toString().padLeft(2, '0')}:${(t % 60).toString().padLeft(2, '0')}';
  }
}

// ================================================================== ayuda

class _HojaAyuda extends StatelessWidget {
  const _HojaAyuda();

  @override
  Widget build(BuildContext context) {
    const puntos = [
      (Icons.add_rounded, 'Cargar', 'Toca el cuadro A o B (o el título) y elige una canción de tu cola, tus me gusta, tus listas o la búsqueda.'),
      (Icons.flag_rounded, 'CUE', 'En pausa, CUE guarda el punto de entrada (en el pulso más cercano). Mantenlo sobre el CUE para oír desde ahí; suéltalo y vuelve. Sonando, vuelve al CUE y se para.'),
      (Icons.sync_rounded, 'SYNC', 'Iguala el tempo con el otro plato y entra en su pulso. Mientras está encendido, Caudal corrige solo los desfases. Mover el tempo a mano lo apaga.'),
      (Icons.swipe_rounded, 'Empujar', 'Sonando, arrastra la onda para adelantar o frenar un poco (como tocar el borde del plato). En pausa, la mueve. Dos toques cambian el zoom.'),
      (Icons.all_inclusive_rounded, 'Bucles', 'De 1 a 16 pulsos, empezando en el pulso más cercano. ½ y ×2 cambian el largo sin cortar.'),
      (Icons.auto_awesome_rounded, 'Efectos', 'Mantén un efecto para usarlo un momento, o tócalo una vez para dejarlo puesto. Corte: abre y cierra el sonido cada ¼ de pulso. Barrido: el filtro baja solo. Freno: se para como un tocadiscos. Repetir: repite el último ½ pulso y al soltar sigue donde iría. El eco y el giro hacia atrás necesitan filtros que el teléfono no tiene: están en Caudal para PC.'),
      (Icons.tune_rounded, 'Mezcla', 'Arrastra las perillas arriba o abajo (dos toques las centran). El filtro: a la izquierda quita agudos, a la derecha quita graves. El crossfader tiene tres curvas: Suave, Mezcla y Corte.'),
      (Icons.fiber_manual_record_rounded, 'Grabar', 'Graba lo que haces y al terminar Caudal lo vuelve a tocar en un archivo (M4A o MP3) con capítulos y la lista de temas, para compartirlo o subirlo a la Comunidad.'),
    ];
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 16, 20, 16), children: [
          const Text('Cómo se usan los Platos', style: estiloTituloSeccion),
          const SizedBox(height: 10),
          for (final (icono, titulo, texto) in puntos)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(icono, color: C.acento, size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(titulo, style: const TextStyle(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text(texto, style: estiloSecundario),
                  ]),
                ),
              ]),
            ),
        ]),
      ),
    );
  }
}
