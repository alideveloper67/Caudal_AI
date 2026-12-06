import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../nucleo/coleccion.dart';
import '../../nucleo/etiquetas_musicbrainz.dart';
import '../comunes.dart';
import '../servicios.dart';
import '../tema.dart';
import 'inicio.dart' show espacioInferior;
import '../../nucleo/duracion_segura.dart';

/// Busca en MusicBrainz para una canción: (propuestas, carátula de la mejor).
typedef BuscarEtiquetas = Future<(List<Json>, Uint8List?)> Function(Json pista);

Future<(List<Json>, Uint8List?)> _buscarReal(Json p) async {
  final props = await buscarEnMusicBrainz('${p['titulo'] ?? ''}', '${p['artista'] ?? ''}',
      segundosDeDouble(p['duracion']));
  if (props.isEmpty) return (props, null);
  return (props, await bajarPortada(props.first));
}

/// Lo que se sabe de una canción en esta pantalla.
class _Estado {
  _Estado(this.pista);
  final Json pista;
  Json? actuales;
  Json? propuesta;
  Map<String, (Object?, Object?)> cambios = {};
  final Set<String> elegidos = {};
  Uint8List? portada;
  bool ponerPortada = false;
  bool buscando = false;
  bool aplicando = false;
  String? aviso;
  String? respaldo; // tras aplicar: para deshacer
}

/// «Arreglar etiquetas»: tus canciones descargadas con el título, artista, álbum, año y carátula
/// que dice MusicBrainz. Se ve el antes y el después, se elige qué cambiar, y se puede deshacer.
class EtiquetasPagina extends StatefulWidget {
  const EtiquetasPagina({super.key, this.pistas, this.herramientas, this.buscar});

  /// Para las pruebas: canciones, ffmpeg y búsqueda de mentira.
  final List<Json>? pistas;
  final HerramientasAudio? herramientas;
  final BuscarEtiquetas? buscar;

  @override
  State<EtiquetasPagina> createState() => _EtiquetasPaginaState();
}

class _EtiquetasPaginaState extends State<EtiquetasPagina> {
  List<_Estado>? _lista;
  bool _todas = false;
  int _hechas = 0;
  bool _parar = false;
  int _respaldos = 0;

  HerramientasAudio get _h => widget.herramientas ?? const HerramientasFfmpegKit();
  BuscarEtiquetas get _buscarFn => widget.buscar ?? _buscarReal;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _cargar());
  }

  @override
  void dispose() {
    _parar = true;
    super.dispose();
  }

  Future<void> _cargar() async {
    if (!mounted) return;
    final col = Caudal.leer(context).coleccion;
    final pistas = widget.pistas ??
        [
          for (final p in await col.descargadas(soloAudio: true))
            if ('${p['archivo'] ?? ''}'.isNotEmpty && !'${p['archivo']}'.startsWith('http') &&
                formatosAudio.contains(extensionDe('${p['archivo']}')))
              p,
        ];
    final n = widget.pistas != null ? 0 : (await respaldos(col)).length;
    if (!mounted) return;
    setState(() {
      _lista = [for (final p in pistas) _Estado(p)];
      _respaldos = n;
    });
  }

  Future<void> _buscarUna(_Estado e) async {
    if (e.buscando) return;
    setState(() {
      e.buscando = true;
      e.aviso = null;
    });
    try {
      e.actuales ??= await etiquetasActuales('${e.pista['archivo']}', _h);
      final (props, portada) = await _buscarFn(e.pista);
      if (!mounted) return;
      if (props.isEmpty) {
        e.aviso = 'MusicBrainz no la conoce.';
      } else {
        e.propuesta = props.first;
        e.cambios = cambiosPropuestos(e.actuales!, e.propuesta!);
        e.elegidos
          ..clear()
          ..addAll(esFiable(e.propuesta) ? e.cambios.keys : const <String>[]);
        e.portada = portada;
        e.ponerPortada = portada != null && conPortada.contains(extensionDe('${e.pista['archivo']}')) &&
            (esFiable(e.propuesta) || e.actuales?['portada'] != true);
        if (e.cambios.isEmpty && portada == null) e.aviso = 'Sus etiquetas ya están bien.';
        if (!esFiable(e.propuesta)) e.aviso = 'No estoy seguro de que sea esta: revisa antes de aplicar.';
      }
    } catch (_) {
      e.aviso = 'No pude preguntar a MusicBrainz (¿sin internet?).';
    }
    if (mounted) setState(() => e.buscando = false);
  }

  Future<void> _buscarTodas() async {
    final lista = _lista;
    if (lista == null || _todas) return;
    setState(() {
      _todas = true;
      _hechas = 0;
      _parar = false;
    });
    for (final e in lista) {
      if (_parar || !mounted) break;
      if (e.propuesta == null && e.respaldo == null) await _buscarUna(e);
      if (mounted) setState(() => _hechas++);
    }
    if (mounted) setState(() => _todas = false);
  }

  Future<void> _aplicar(_Estado e) async {
    final s = Caudal.leer(context);
    final col = s.coleccion;
    final prop = e.propuesta;
    if (prop == null) return;
    final cambios = <String, dynamic>{
      for (final c in e.elegidos) c: prop[c],
      if (e.elegidos.contains('pista') && prop['pistas'] != null) 'pistas': prop['pistas'],
      if (e.elegidos.contains('album') && '${prop['artista_album'] ?? ''}'.isNotEmpty) 'artista_album': prop['artista_album'],
    };
    final portada = e.ponerPortada ? e.portada : null;
    if (cambios.isEmpty && portada == null) {
      s.avisar('No elegiste nada que cambiar');
      return;
    }
    setState(() => e.aplicando = true);
    final archivo = '${e.pista['archivo']}';
    try {
      final respaldo = await aplicarEtiquetas(archivo, cambios, _h,
          portadaBytes: portada, carpetaRespaldos: await carpetaRespaldo(col));
      await anotarRespaldo(col, archivo, respaldo, e.pista['descarga_id'], e.actuales ?? const {});
      await ponerEnColeccion(col, e.pista['descarga_id'],
          titulo: cambios['titulo'] as String?, artista: cambios['artista'] as String?);
      e.respaldo = respaldo;
      e.aviso = 'Listo. El original quedó guardado por si quieres deshacer.';
      _respaldos++;
    } on ErrorEtiquetas catch (err) {
      e.aviso = err.mensaje;
    } catch (_) {
      e.aviso = 'No se pudo escribir; el archivo no se tocó.';
    }
    if (mounted) setState(() => e.aplicando = false);
  }

  Future<void> _deshacer(_Estado e) async {
    final col = Caudal.leer(context).coleccion;
    final r = e.respaldo;
    if (r == null) return;
    try {
      await deshacerEtiquetas('${e.pista['archivo']}', r);
      await quitarRespaldo(col, r);
      final antes = e.actuales ?? const {};
      await ponerEnColeccion(col, e.pista['descarga_id'],
          titulo: '${e.pista['titulo'] ?? ''}', artista: '${e.pista['artista'] ?? antes['artista'] ?? ''}');
      e.respaldo = null;
      e.aviso = 'Vuelve a estar como antes.';
      _respaldos = _respaldos > 0 ? _respaldos - 1 : 0;
    } on ErrorEtiquetas catch (err) {
      e.aviso = err.mensaje;
    }
    if (mounted) setState(() {});
  }

  Future<void> _vaciar() async {
    final s = Caudal.leer(context);
    final ok = await confirmar(context, 'Borrar copias de respaldo',
        'Se borran las copias de los originales. Después ya no se podrá deshacer.');
    if (!ok) return;
    final bytes = await vaciarRespaldos(s.coleccion);
    for (final e in _lista ?? const <_Estado>[]) {
      e.respaldo = null;
    }
    if (!mounted) return;
    setState(() => _respaldos = 0);
    s.avisar('Copias borradas (${(bytes / 1e6).toStringAsFixed(1)} MB liberados)');
  }

  @override
  Widget build(BuildContext context) {
    final lista = _lista;
    return Scaffold(
      appBar: AppBar(title: const Text('Arreglar etiquetas')),
      body: kIsWeb
          ? const Vacio(icono: Icons.sell_outlined, titulo: 'Solo en la app',
              texto: 'En el navegador no se pueden reescribir tus archivos.')
          : lista == null
              ? const Esqueleto(filas: true)
              : ListView(padding: const EdgeInsets.only(bottom: espacioInferior), children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(Esp.lado, Esp.s, Esp.lado, Esp.s),
                    child: Text(
                      'Busco cada canción en MusicBrainz (solo envío título, artista y duración) y te propongo '
                      'título, artista, álbum, año, número de pista y carátula. El sonido no se toca y el '
                      'original queda guardado por si quieres deshacer.',
                      style: estiloSecundario,
                    ),
                  ),
                  if (lista.isEmpty)
                    const Vacio(icono: Icons.download_for_offline_outlined, titulo: 'No hay música descargada',
                        texto: 'Descarga canciones y aquí podrás arreglar sus etiquetas.')
                  else
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: Esp.lado),
                      child: _todas
                          ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Row(children: [
                                Expanded(child: Text('Buscando $_hechas de ${lista.length}…',
                                    style: const TextStyle(fontWeight: FontWeight.w700))),
                                TextButton(onPressed: () => setState(() => _parar = true), child: const Text('Detener')),
                              ]),
                              LinearProgressIndicator(value: lista.isEmpty ? null : _hechas / lista.length),
                              const SizedBox(height: Esp.xs),
                              const Text('Una consulta por segundo, como pide MusicBrainz.', style: estiloDetalle),
                            ])
                          : FilledButton.icon(
                              onPressed: _buscarTodas,
                              icon: const Icon(Icons.travel_explore_rounded),
                              label: Text('Buscar las ${lista.length}'),
                            ),
                    ),
                  const SizedBox(height: Esp.s),
                  for (final e in lista)
                    _Fila(
                      e: e,
                      alBuscar: () => _buscarUna(e),
                      alAplicar: () => _aplicar(e),
                      alDeshacer: () => _deshacer(e),
                      alCambiar: () => setState(() {}),
                    ),
                  if (_respaldos > 0)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.l, Esp.lado, 0),
                      child: OutlinedButton.icon(
                        onPressed: _vaciar,
                        icon: const Icon(Icons.delete_sweep_outlined),
                        label: Text('Borrar copias de respaldo ($_respaldos)'),
                      ),
                    ),
                ]),
    );
  }
}

class _Fila extends StatelessWidget {
  const _Fila({required this.e, required this.alBuscar, required this.alAplicar, required this.alDeshacer,
      required this.alCambiar});
  final _Estado e;
  final VoidCallback alBuscar, alAplicar, alDeshacer, alCambiar;

  @override
  Widget build(BuildContext context) {
    final p = e.pista;
    final hayPropuesta = e.propuesta != null && e.respaldo == null;
    return Card(
      margin: const EdgeInsets.fromLTRB(Esp.lado, Esp.xs, Esp.lado, Esp.xs),
      color: C.superficie,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Esp.m, Esp.s, Esp.s, Esp.s),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Portada(url: '${p['miniatura'] ?? ''}', lado: 44, radio: 4),
            const SizedBox(width: Esp.s),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${p['titulo'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloTituloFila),
                Text('${p['artista'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloDetalle),
              ]),
            ),
            if (e.buscando || e.aplicando)
              const Padding(
                padding: EdgeInsets.all(Esp.s),
                child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
              )
            else if (e.respaldo != null)
              TextButton(onPressed: alDeshacer, child: const Text('Deshacer'))
            else
              IconButton(tooltip: 'Buscar en MusicBrainz', icon: const Icon(Icons.search_rounded), onPressed: alBuscar),
          ]),
          if (e.aviso != null)
            Padding(padding: const EdgeInsets.only(top: Esp.xs), child: Text(e.aviso!, style: estiloDetalle)),
          if (hayPropuesta) ...[
            const SizedBox(height: Esp.xs),
            Text('Confianza ${((e.propuesta!['confianza'] as num? ?? 0) * 100).round()} %', style: estiloDetalle),
            for (final (campo, texto) in camposEtiquetas)
              if (e.cambios[campo] case (final antes, final despues))
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: e.elegidos.contains(campo),
                  onChanged: (v) {
                    v == true ? e.elegidos.add(campo) : e.elegidos.remove(campo);
                    alCambiar();
                  },
                  title: Text(texto, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text.rich(TextSpan(children: [
                    TextSpan(
                        text: '${antes == null || '$antes'.isEmpty ? '(vacío)' : antes}',
                        style: const TextStyle(color: C.texto3, decoration: TextDecoration.lineThrough)),
                    const TextSpan(text: '  →  '),
                    TextSpan(text: '$despues', style: const TextStyle(color: C.texto)),
                  ])),
                ),
            if (e.portada != null && conPortada.contains(extensionDe('${p['archivo']}')))
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: e.ponerPortada,
                onChanged: (v) {
                  e.ponerPortada = v == true;
                  alCambiar();
                },
                title: const Text('Carátula', style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(e.actuales?['portada'] == true ? 'Reemplaza la que tiene' : 'No tiene: se añade',
                    style: estiloDetalle),
                secondary: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: Image.memory(e.portada!, width: 48, height: 48, fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const SizedBox(width: 48, height: 48)),
                ),
              ),
            if (e.cambios.isNotEmpty || e.portada != null)
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(onPressed: e.aplicando ? null : alAplicar, child: const Text('Aplicar')),
              ),
          ],
        ]),
      ),
    );
  }
}
