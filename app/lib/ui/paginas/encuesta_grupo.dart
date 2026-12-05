import 'dart:async';

import 'package:flutter/material.dart';

import '../../nucleo/coleccion.dart' show Json;
import '../../nucleo/dedicatorias.dart';
import '../../nucleo/grupos.dart';
import '../../nucleo/nube.dart';
import '../../reproduccion/reproductor.dart' show EstadoRepro;
import '../comunes.dart';
import '../premium/dedicatoria_ui.dart' show controlDeReproductor;
import '../premium/elegir_cancion.dart';
import '../servicios.dart';
import '../tema.dart';
import 'perfil_comun.dart';

/// Encuestas musicales de los grupos (supabase/grupos_encuestas.sql): la tarjeta que se ve en la
/// conversación (opciones con carátula, fragmento para escuchar, barras de resultado, ganadora) y la hoja
/// para armar una.

String _error(Object e) =>
    e is ErrorNube ? e.mensaje : 'No se pudo conectar. Revisa tu internet y vuelve a probar.';

// ============================================================ la tarjeta

class TarjetaEncuesta extends StatefulWidget {
  const TarjetaEncuesta({
    super.key,
    required this.encuesta,
    required this.alCambiar,
    this.api,
    this.ancho = 320,
  });

  final Encuesta encuesta;
  final Grupos? api;

  /// La página guarda la encuesta (así el sondeo y los votos se ven en el mismo sitio).
  final ValueChanged<Encuesta> alCambiar;
  final double ancho;

  @override
  State<TarjetaEncuesta> createState() => _TarjetaEncuestaState();
}

class _TarjetaEncuestaState extends State<TarjetaEncuesta> {
  int _turno = 0;
  bool _ocupada = false;
  int? _sonandoN;
  SonarFragmento? _sonador;
  Servicios? _s;
  Timer? _reloj;

  Encuesta get _e => widget.encuesta;

  @override
  void initState() {
    super.initState();
    _programarCierre();
  }

  @override
  void didUpdateWidget(TarjetaEncuesta viejo) {
    super.didUpdateWidget(viejo);
    if (viejo.encuesta.cierra != _e.cierra || viejo.encuesta.abierta != _e.abierta) _programarCierre();
  }

  /// Al llegar la hora de cierre la tarjeta se redibuja sola (cerrada), sin esperar a la base.
  void _programarCierre() {
    _reloj?.cancel();
    final c = _e.cierra;
    if (!_e.abierta || c == null) return;
    final falta = c.difference(DateTime.now());
    if (falta.isNegative || falta > const Duration(hours: 2)) return;
    _reloj = Timer(falta + const Duration(seconds: 1), () {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _reloj?.cancel();
    final sonador = _sonador;
    if (sonador != null) {
      sonador.cancelar();
      _pausarSiSuena(_sonandoN);
    }
    super.dispose();
  }

  void _pausarSiSuena(int? n) {
    final s = _s;
    if (s == null || n == null) return;
    OpcionEncuesta? o;
    for (final x in _e.opciones) {
      if (x.n == n) o = x;
    }
    if (o == null || !o.esCancion) return;
    if ('${s.reproductor.actual?['video_id'] ?? ''}' == '${o.pista!['video_id']}' &&
        s.reproductor.estado == EstadoRepro.sonando) {
      unawaited(s.reproductor.pausar());
    }
  }

  // ---------------------------------------------------------------- votar y cerrar
  Future<void> _votar(OpcionEncuesta o) async {
    final api = widget.api;
    if (api == null || !_e.abiertaAhora()) return;
    final antes = _e;
    final elegidas = antes.alTocar(o.n);
    final turno = ++_turno;
    widget.alCambiar(antes.conVoto(elegidas)); // se ve al instante
    try {
      final r = await api.votar(antes.mensaje, elegidas);
      if (mounted && turno == _turno) widget.alCambiar(r);
    } catch (e) {
      if (!mounted || turno != _turno) return;
      widget.alCambiar(antes);
      Caudal.leer(context).avisar(_error(e));
    }
  }

  Future<void> _cerrar() async {
    final api = widget.api;
    if (api == null) return;
    final si = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Cerrar la encuesta?'),
        content: const Text('Nadie más podrá votar y se verá cuál ganó.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Seguir abierta')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Cerrar')),
        ],
      ),
    );
    if (si != true || !mounted) return;
    setState(() => _ocupada = true);
    try {
      widget.alCambiar(await api.cerrarEncuesta(_e.mensaje));
    } catch (e) {
      if (mounted) Caudal.leer(context).avisar(_error(e));
    } finally {
      if (mounted) setState(() => _ocupada = false);
    }
  }

  // ---------------------------------------------------------------- escuchar
  Future<void> _fragmento(OpcionEncuesta o) async {
    final pista = o.pista;
    if (pista == null) return;
    final s = _s = Caudal.leer(context);
    final anterior = _sonador;
    if (anterior != null) {
      anterior.cancelar();
      _sonador = null;
      final eraEsta = _sonandoN == o.n;
      _pausarSiSuena(_sonandoN);
      setState(() => _sonandoN = null);
      if (eraEsta) return; // tocar otra vez la misma la calla
    }
    final sonador = SonarFragmento(controlDeReproductor(s.reproductor), largo: Encuesta.duracionFragmento);
    _sonador = sonador;
    setState(() => _sonandoN = o.n);
    await sonador.iniciar(pista, Dedicatoria(mensaje: '', inicio: Encuesta.inicioFragmento(pista)));
    if (mounted && identical(_sonador, sonador)) {
      setState(() {
        _sonador = null;
        _sonandoN = null;
      });
    }
  }

  Future<void> _ponerGanadora() async {
    final p = _e.cancionGanadora;
    if (p == null) return;
    _sonador?.cancelar();
    _sonador = null;
    setState(() => _sonandoN = null);
    await Caudal.leer(context).reproducirPista(context, p);
  }

  Future<void> _hacerLista() async {
    final s = Caudal.leer(context);
    final canciones = _e.canciones;
    if (canciones.isEmpty) return;
    var base = 'Encuesta: ${_e.pregunta}';
    if (base.length > 60) base = '${base.substring(0, 59).trimRight()}…';
    int? id;
    var nombre = base;
    for (var i = 1; i <= 9 && id == null; i++) {
      nombre = i == 1 ? base : '$base ($i)';
      try {
        id = await s.coleccion.crearLista(nombre, descripcion: 'Las opciones de una encuesta de un grupo');
      } on FormatException {
        // ya hay una con ese nombre: se prueba con el siguiente número
      }
    }
    if (id == null) {
      s.avisar('No se pudo crear la lista. Prueba otra vez.');
      return;
    }
    final lista = id;
    await s.coleccion.agregarAListaDetalle(lista, canciones);
    s.avisar('Lista «$nombre» creada con ${canciones.length} ${canciones.length == 1 ? 'canción' : 'canciones'}',
        deshacer: () => s.coleccion.borrarLista(lista));
  }

  Future<void> _verVotos() async {
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: C.panel,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.75),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.l, Esp.lado, Esp.l), children: [
            Text(_e.pregunta, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
            const SizedBox(height: 2),
            Text('${_e.votantes} ${_e.votantes == 1 ? 'persona votó' : 'personas votaron'}', style: estiloSecundario),
            for (final o in [..._e.opciones]..sort((a, b) => b.votos.compareTo(a.votos))) ...[
              const SizedBox(height: Esp.m),
              Row(children: [
                if (o.esCancion) Portada(url: o.miniatura, lado: 28, radio: 5) else Icon(Icons.short_text_rounded, color: C.acento),
                const SizedBox(width: 8),
                Expanded(child: Text(o.titulo, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w800))),
                Text('${o.votos}', style: TextStyle(fontWeight: FontWeight.w900, color: C.acento)),
              ]),
              const SizedBox(height: 4),
              if (o.votos == 0)
                const Text('Nadie todavía', style: estiloDetalle)
              else
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final v in o.votantes)
                    Chip(
                      visualDensity: VisualDensity.compact,
                      avatar: AvatarPerfil(nombre: v.visible, fotoUrl: v.fotoUrl, radio: 11),
                      label: Text(v.visible, overflow: TextOverflow.ellipsis),
                    ),
                  if (o.sinNombre > 0)
                    Chip(
                      visualDensity: VisualDensity.compact,
                      label: Text(o.votantes.isEmpty
                          ? '${o.sinNombre} ${o.sinNombre == 1 ? 'voto' : 'votos'} sin nombre'
                          : 'y ${o.sinNombre} más'),
                    ),
                ]),
            ],
            const SizedBox(height: Esp.m),
            const Text('Algunos votos no muestran el nombre de quien votó.', style: estiloDetalle),
          ]),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- dibujo
  @override
  Widget build(BuildContext context) {
    final e = _e;
    final abierta = e.abiertaAhora();
    final resultados = e.heVotado || !abierta || e.mia;
    final ganadoras = abierta ? const <OpcionEncuesta>[] : e.ganadoras;
    final empate = ganadoras.length > 1;
    return Container(
      width: widget.ancho,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color.lerp(C.superficie2, C.acento, 0.14)!, C.superficie2],
        ),
        border: Border.all(color: C.acento.withValues(alpha: 0.35)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          Container(
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(color: C.acento.withValues(alpha: 0.2), shape: BoxShape.circle),
            child: Icon(Icons.poll_rounded, size: 16, color: C.acento),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text('Encuesta · ${e.reglas}', maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: C.acento, letterSpacing: 0.2)),
          ),
          _Etiqueta(
            texto: e.textoCierre(),
            icono: abierta ? Icons.schedule_rounded : Icons.lock_clock_rounded,
            fuerte: !abierta,
          ),
        ]),
        const SizedBox(height: 8),
        Text(e.pregunta, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w900, height: 1.25)),
        const SizedBox(height: 2),
        Text(
          !abierta
              ? (ganadoras.isEmpty ? 'Cerró sin votos.' : empate ? 'Terminó en empate.' : 'Ya hay ganadora.')
              : e.varias
                  ? 'Toca una o varias opciones.'
                  : 'Toca una opción para votar.',
          style: estiloDetalle,
        ),
        const SizedBox(height: 8),
        for (final o in e.opciones)
          _FilaOpcion(
            key: ValueKey('opcion-${e.mensaje}-${o.n}'),
            opcion: o,
            parte: resultados ? e.parte(o) : 0,
            porcentaje: resultados ? e.porcentaje(o) : null,
            varias: e.varias,
            ganadora: o.ganadora && !abierta,
            sonando: _sonandoN == o.n,
            alTocar: abierta && widget.api != null ? () => _votar(o) : null,
            alEscuchar: o.esCancion ? () => _fragmento(o) : null,
          ),
        const SizedBox(height: 4),
        Row(children: [
          Expanded(
            child: Text(
              e.votantes == 0 ? 'Nadie votó todavía' : '${e.votantes} ${e.votantes == 1 ? 'persona votó' : 'personas votaron'}',
              style: estiloDetalle,
            ),
          ),
          if (!e.anonima && e.votantes > 0 && resultados)
            TextButton(
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
              onPressed: _verVotos,
              child: const Text('Ver votos'),
            ),
          if (e.puedoCerrar && abierta)
            TextButton(
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
              onPressed: _ocupada ? null : _cerrar,
              child: const Text('Cerrar'),
            ),
        ]),
        if (!abierta && (e.cancionGanadora != null || e.canciones.isNotEmpty)) ...[
          const SizedBox(height: 4),
          Wrap(spacing: 8, runSpacing: 6, children: [
            if (e.cancionGanadora != null)
              FilledButton.icon(
                onPressed: _ponerGanadora,
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('Poner la ganadora'),
              ),
            if (e.canciones.isNotEmpty)
              OutlinedButton.icon(
                onPressed: _hacerLista,
                icon: const Icon(Icons.playlist_add_rounded),
                label: const Text('Hacer lista con las opciones'),
              ),
          ]),
        ],
      ]),
    );
  }
}

class _Etiqueta extends StatelessWidget {
  const _Etiqueta({required this.texto, required this.icono, this.fuerte = false});
  final String texto;
  final IconData icono;
  final bool fuerte;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: fuerte ? C.superficie3 : C.acento.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icono, size: 12, color: fuerte ? C.texto2 : C.acento),
          const SizedBox(width: 3),
          Text(texto, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: fuerte ? C.texto2 : C.acento)),
        ]),
      );
}

class _FilaOpcion extends StatelessWidget {
  const _FilaOpcion({
    super.key,
    required this.opcion,
    required this.parte,
    required this.porcentaje,
    required this.varias,
    required this.ganadora,
    required this.sonando,
    this.alTocar,
    this.alEscuchar,
  });

  final OpcionEncuesta opcion;
  final double parte;

  /// Nulo: todavía no se enseñan los resultados (no votaste).
  final int? porcentaje;
  final bool varias;
  final bool ganadora;
  final bool sonando;
  final VoidCallback? alTocar;
  final VoidCallback? alEscuchar;

  @override
  Widget build(BuildContext context) {
    final o = opcion;
    final quieto = MediaQuery.maybeDisableAnimationsOf(context) == true;
    final marca = o.mia
        ? Icon(varias ? Icons.check_box_rounded : Icons.check_circle_rounded, size: 20, color: C.acento)
        : Icon(varias ? Icons.check_box_outline_blank_rounded : Icons.radio_button_unchecked_rounded,
            size: 20, color: C.texto3);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Semantics(
        button: alTocar != null,
        selected: o.mia,
        label: [
          o.titulo,
          if (o.artista.isNotEmpty) o.artista,
          if (porcentaje != null) '$porcentaje por ciento, ${o.votos} ${o.votos == 1 ? 'voto' : 'votos'}',
          if (ganadora) 'ganadora',
        ].join(', '),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: alTocar,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                color: C.superficie.withValues(alpha: 0.55),
                border: Border.all(
                    color: ganadora ? C.acento : o.mia ? C.acento.withValues(alpha: 0.6) : C.borde, width: ganadora ? 1.6 : 1),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(children: [
                // la barra de resultado crece animada
                Positioned.fill(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(end: parte),
                      duration: quieto ? Duration.zero : const Duration(milliseconds: 700),
                      curve: Mov.curvaEntrada,
                      builder: (_, v, _) => FractionallySizedBox(
                        widthFactor: v.clamp(0.0, 1.0),
                        heightFactor: 1,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(colors: [
                              C.acento.withValues(alpha: ganadora ? 0.42 : 0.26),
                              C.acento.withValues(alpha: ganadora ? 0.30 : 0.14),
                            ]),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 7, 6, 7),
                  child: Row(children: [
                    marca,
                    const SizedBox(width: 8),
                    if (o.esCancion)
                      Portada(url: o.miniatura, lado: 40, radio: 7)
                    else
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(color: C.superficie3, borderRadius: BorderRadius.circular(7)),
                        child: Icon(Icons.short_text_rounded, color: C.texto2),
                      ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                        if (ganadora)
                          Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(Icons.emoji_events_rounded, size: 13, color: C.acento),
                            const SizedBox(width: 3),
                            Text('Ganadora', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: C.acento)),
                          ]),
                        Text(o.titulo, maxLines: 2, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14, height: 1.2)),
                        if (o.artista.isNotEmpty)
                          Text(o.artista, maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12, color: C.texto2)),
                      ]),
                    ),
                    if (alEscuchar != null)
                      IconButton(
                        tooltip: sonando ? 'Callar el fragmento' : 'Escuchar un fragmento',
                        visualDensity: VisualDensity.compact,
                        onPressed: alEscuchar,
                        icon: Icon(sonando ? Icons.stop_circle_rounded : Icons.headphones_rounded,
                            color: sonando ? C.acento : C.texto2),
                      ),
                    if (porcentaje != null)
                      SizedBox(
                        width: 44,
                        child: Text('$porcentaje %', textAlign: TextAlign.right,
                            style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13, color: ganadora ? C.acento : C.texto)),
                      ),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

// ============================================================ armar una encuesta

class _OpcionEnHoja {
  _OpcionEnHoja.cancion(Json this.pista) : campo = null;
  _OpcionEnHoja.texto() : pista = null, campo = TextEditingController();
  final Json? pista;
  final TextEditingController? campo;

  OpcionNueva get comoNueva => pista != null ? OpcionNueva.cancion(pista!) : OpcionNueva.texto(campo!.text);
}

/// La hoja para armar una encuesta. Devuelve lo publicado (mensaje y encuesta) o nulo.
Future<(MensajeGrupo, Encuesta)?> hojaCrearEncuesta(BuildContext context, {required Grupos api, required String grupo}) {
  return showModalBottomSheet<(MensajeGrupo, Encuesta)>(
    context: context,
    isScrollControlled: true,
    useRootNavigator: true,
    useSafeArea: true,
    backgroundColor: C.panel,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (_) => HojaCrearEncuesta(api: api, grupo: grupo),
  );
}

class HojaCrearEncuesta extends StatefulWidget {
  const HojaCrearEncuesta({super.key, required this.api, required this.grupo, this.elegir});
  final Grupos api;
  final String grupo;

  /// Cómo se elige una canción (se cambia en las pruebas).
  final Future<Json?> Function(BuildContext context)? elegir;

  @override
  State<HojaCrearEncuesta> createState() => _HojaCrearEncuestaState();
}

class _HojaCrearEncuestaState extends State<HojaCrearEncuesta> {
  final _pregunta = TextEditingController();
  final List<_OpcionEnHoja> _opciones = [];
  bool _varias = false;
  bool _anonima = false;
  CierreEncuesta _cierre = CierreEncuesta.unDia;
  bool _publicando = false;
  String? _fallo;

  @override
  void dispose() {
    _pregunta.dispose();
    for (final o in _opciones) {
      o.campo?.dispose();
    }
    super.dispose();
  }

  bool get _llena => _opciones.length >= Encuesta.maxOpciones;

  Future<void> _anadirCancion() async {
    if (_llena) return;
    final p = await (widget.elegir ?? (c) => elegirCancion(c, titulo: 'Elige una canción para la encuesta'))(context);
    if (p == null || !mounted) return;
    if ('${p['video_id'] ?? ''}'.isEmpty) {
      setState(() => _fallo = 'Solo se pueden poner canciones de YouTube Music, no archivos del teléfono.');
      return;
    }
    if (_opciones.any((o) => o.pista != null && '${o.pista!['video_id']}' == '${p['video_id']}')) {
      setState(() => _fallo = 'Esa canción ya está en la encuesta.');
      return;
    }
    setState(() {
      _opciones.add(_OpcionEnHoja.cancion(p));
      _fallo = null;
    });
  }

  void _anadirTexto() {
    if (_llena) return;
    setState(() {
      _opciones.add(_OpcionEnHoja.texto()..campo!.addListener(() => setState(() {})));
      _fallo = null;
    });
  }

  void _quitar(_OpcionEnHoja o) {
    setState(() => _opciones.remove(o));
    o.campo?.dispose();
  }

  Future<void> _publicar() async {
    final nuevas = [for (final o in _opciones) o.comoNueva];
    final problema = Encuesta.problema(_pregunta.text, nuevas);
    if (problema != null) {
      setState(() => _fallo = problema);
      return;
    }
    setState(() {
      _publicando = true;
      _fallo = null;
    });
    try {
      final r = await widget.api.crearEncuesta(widget.grupo,
          pregunta: _pregunta.text, opciones: nuevas, varias: _varias, anonima: _anonima, cierre: _cierre);
      if (mounted) Navigator.of(context).pop(r);
    } catch (e) {
      if (mounted) {
        setState(() {
          _publicando = false;
          _fallo = _error(e);
        });
      }
    }
  }

  Widget _filaOpcion(int i, _OpcionEnHoja o) {
    final quitar = IconButton(
      tooltip: 'Quitar esta opción',
      icon: const Icon(Icons.close_rounded, size: 20),
      onPressed: () => _quitar(o),
    );
    final numero = CircleAvatar(
      radius: 12,
      backgroundColor: C.acento.withValues(alpha: 0.18),
      child: Text('${i + 1}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: C.acento)),
    );
    if (o.pista != null) {
      final p = o.pista!;
      return Padding(
        key: ObjectKey(o),
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          numero,
          const SizedBox(width: 10),
          Portada(url: '${p['miniatura'] ?? ''}', lado: 44, radio: 8),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${p['titulo'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w800)),
              Text('${p['artista'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
            ]),
          ),
          quitar,
        ]),
      );
    }
    return Padding(
      key: ObjectKey(o),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        numero,
        const SizedBox(width: 10),
        Expanded(
          child: TextField(
            controller: o.campo,
            maxLength: Encuesta.maxTextoOpcion,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              hintText: 'Escribe la opción',
              counterText: '',
              isDense: true,
              filled: true,
              fillColor: C.superficie2,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
            ),
          ),
        ),
        quitar,
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cuantas = _opciones.length;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.92),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(Esp.lado + 4, Esp.m, Esp.lado + 4, Esp.xl),
          children: [
            Center(
              child: Container(width: 38, height: 4, decoration: BoxDecoration(color: C.borde, borderRadius: BorderRadius.circular(4))),
            ),
            const SizedBox(height: Esp.m),
            Row(children: [
              Icon(Icons.poll_rounded, color: C.acento),
              const SizedBox(width: 8),
              const Expanded(child: Text('Hacer una encuesta', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900))),
            ]),
            const SizedBox(height: 4),
            const Text('Pregunta al grupo y deja que voten entre canciones o lo que quieras.', style: estiloSecundario),
            const SizedBox(height: Esp.m),
            TextField(
              controller: _pregunta,
              maxLength: Encuesta.maxPregunta,
              minLines: 1,
              maxLines: 3,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Pregunta', hintText: 'Ej.: ¿Cuál ponemos en la previa?'),
            ),
            const SizedBox(height: Esp.s),
            Row(children: [
              const Expanded(child: Text('Opciones', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15))),
              Text('$cuantas de ${Encuesta.maxOpciones}', style: estiloDetalle),
            ]),
            if (_opciones.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 6),
                child: Text('Añade de 2 a 6 opciones: canciones de la búsqueda o textos cortos.', style: estiloDetalle),
              ),
            for (var i = 0; i < _opciones.length; i++) _filaOpcion(i, _opciones[i]),
            if (!_llena) ...[
              const SizedBox(height: 6),
              Wrap(spacing: 8, runSpacing: 6, children: [
                FilledButton.tonalIcon(
                  onPressed: _anadirCancion,
                  icon: const Icon(Icons.library_music_rounded),
                  label: const Text('Añadir canción'),
                ),
                OutlinedButton.icon(
                  onPressed: _anadirTexto,
                  icon: const Icon(Icons.short_text_rounded),
                  label: const Text('Añadir texto'),
                ),
              ]),
            ],
            const SizedBox(height: Esp.m),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _varias,
              onChanged: (v) => setState(() => _varias = v),
              title: const Text('Varias respuestas', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: const Text('Cada persona puede elegir más de una opción.', style: estiloDetalle),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _anonima,
              onChanged: (v) => setState(() => _anonima = v),
              title: const Text('Anónima', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: const Text('Nadie ve quién votó qué, ni quien modera el grupo.', style: estiloDetalle),
            ),
            const SizedBox(height: 6),
            const Text('Cierra en', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 6, children: [
              for (final c in CierreEncuesta.values)
                ChoiceChip(
                  label: Text(c.etiqueta),
                  selected: _cierre == c,
                  onSelected: (_) => setState(() => _cierre = c),
                ),
            ]),
            const SizedBox(height: 6),
            const Text('Quien hace la encuesta o quien modera el grupo puede cerrarla antes.', style: estiloDetalle),
            if (_fallo != null) ...[
              const SizedBox(height: Esp.s),
              Text(_fallo!, style: TextStyle(color: Colors.red.shade300, fontWeight: FontWeight.w700)),
            ],
            const SizedBox(height: Esp.m),
            FilledButton.icon(
              onPressed: _publicando ? null : _publicar,
              icon: const Icon(Icons.send_rounded),
              label: Text(_publicando ? 'Publicando…' : 'Publicar encuesta'),
            ),
          ],
        ),
      ),
    );
  }
}
