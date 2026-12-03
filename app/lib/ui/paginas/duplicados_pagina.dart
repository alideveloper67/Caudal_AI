import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../nucleo/coleccion.dart';
import '../../nucleo/duplicados.dart';
import '../comunes.dart';
import '../servicios.dart';
import '../tema.dart';
import 'inicio.dart' show espacioInferior;

/// «Repetidas por su sonido»: escucha tu música y junta las canciones que suenan igual aunque se
/// llamen distinto. Propone con cuál quedarse y deja marcadas solo las que son la misma grabación.
class DuplicadosPagina extends StatefulWidget {
  const DuplicadosPagina({super.key, this.buscador});

  /// Para las pruebas: un buscador ya preparado.
  final BuscadorDuplicados? buscador;

  @override
  State<DuplicadosPagina> createState() => _DuplicadosPaginaState();
}

class _DuplicadosPaginaState extends State<DuplicadosPagina> {
  BuscadorDuplicados? _b;
  bool _conInternet = false;
  final Set<String> _marcadas = {};
  List<GrupoVista>? _vistos;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_b == null) {
      _b = widget.buscador ?? BuscadorDuplicados(Caudal.leer(context).coleccion);
      _b!.addListener(_alAvanzar);
      _alAvanzar();
    }
  }

  @override
  void dispose() {
    _b?.removeListener(_alAvanzar);
    _b?.cancelar();
    super.dispose();
  }

  void _alAvanzar() {
    if (!mounted) return;
    final g = _b!.grupos;
    if (g != null && !identical(g, _vistos)) {
      // de entrada, marcadas solo las copias de la misma grabación (lo «en vivo» decide la persona)
      _vistos = g;
      _marcadas
        ..clear()
        ..addAll([for (final grupo in g) for (final m in grupo.miembros) if (m.mismaGrabacion) m.clave]);
    }
    setState(() {});
  }

  Future<void> _buscar() async {
    final s = Caudal.leer(context);
    await _b!.buscar(
      origenInternet: _conInternet && !kIsWeb
          ? (p) async {
              final vid = '${p['video_id'] ?? ''}';
              if (vid.isEmpty) return null;
              try {
                final f = await s.streams.resolver(vid, video: false, calidad: s.ajustes.texto('calidad_audio'));
                if (f.archivo.isNotEmpty) return f.archivo;
                return f.url.startsWith('http') ? f.url : null;
              } catch (_) {
                return null;
              }
            }
          : null,
    );
    final b = _b!;
    if (mounted && b.fallidas > 0) {
      s.avisar('No pude escuchar ${b.fallidas} ${b.fallidas == 1 ? 'canción' : 'canciones'}.');
    }
  }

  List<Json> get _elegidas => [
        for (final g in _vistos ?? const <GrupoVista>[])
          for (final m in g.miembros)
            if (_marcadas.contains(m.clave)) m.pista,
      ];

  /// Quita lo marcado de todas tus listas, con un solo «Deshacer».
  Future<void> _quitarDeListas() async {
    final s = Caudal.leer(context);
    final col = s.coleccion;
    final claves = {for (final p in _elegidas) '${p['clave']}'};
    final cambios = <(int, List<String>, List<Json>)>[]; // (lista, orden de antes, quitadas)
    for (final l in await col.listas()) {
      final id = (l['id'] as num).toInt();
      final pistas = await col.pistasDeLista(id);
      final quitar = [for (final p in pistas) if (claves.contains('${p['clave']}')) p];
      if (quitar.isEmpty) continue;
      cambios.add((id, [for (final p in pistas) '${p['clave']}'], quitar));
      await col.quitarVariasDeLista(id, [for (final p in quitar) '${p['clave']}']);
    }
    if (cambios.isEmpty) {
      s.avisar('Lo marcado no está en ninguna de tus listas');
      return;
    }
    final n = cambios.fold<int>(0, (a, c) => a + c.$3.length);
    s.avisar('Quitadas de tus listas ($n)', deshacer: () async {
      for (final (id, antes, quitadas) in cambios) {
        await col.agregarALista(id, quitadas);
        await col.moverEnLista(id, antes);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final b = _b!;
    final grupos = _vistos;
    final hay = _marcadas.isNotEmpty;
    return Scaffold(
      appBar: AppBar(title: const Text('Repetidas por su sonido')),
      body: ListView(padding: const EdgeInsets.fromLTRB(0, Esp.s, 0, espacioInferior + 70), children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Esp.lado),
          child: Text(
            'Caudal escucha el principio de cada canción tuya y junta las que suenan igual, aunque tengan '
            'otro nombre. Propone con cuál quedarte: la descargada, la de mejor calidad o la que más escuchas.',
            style: estiloSecundario,
          ),
        ),
        if (!kIsWeb)
          SwitchListTile(
            value: _conInternet,
            onChanged: b.trabajando ? null : (v) => setState(() => _conInternet = v),
            title: const Text('Incluir las que solo suenan por internet'),
            subtitle: Text(
              b.soloInternet > 0
                  ? 'Hay ${b.soloInternet} así. Baja un trozo de cada una: tarda y gasta datos.'
                  : 'Baja un trozo de cada una: tarda y gasta datos.',
              style: estiloDetalle,
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.s, Esp.lado, Esp.s),
          child: b.trabajando ? _Avance(b: b) : FilledButton.icon(
            onPressed: kIsWeb ? null : _buscar,
            icon: const Icon(Icons.graphic_eq_rounded),
            label: Text(grupos == null ? 'Buscar repetidas' : 'Buscar otra vez'),
          ),
        ),
        if (kIsWeb)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: Esp.lado),
            child: Text('En el navegador no se puede escuchar tu música para compararla.', style: estiloDetalle),
          ),
        if (grupos != null && !b.trabajando) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.s, Esp.lado, Esp.xs),
            child: Text(
              grupos.isEmpty
                  ? 'Escuché ${b.analizadas} canciones y no hay repetidas.'
                  : '${grupos.length} ${grupos.length == 1 ? 'grupo' : 'grupos'} entre ${b.analizadas} canciones',
              style: estiloTituloSeccion.copyWith(fontSize: 18),
            ),
          ),
          for (final g in grupos) _Grupo(grupo: g, marcadas: _marcadas, alCambiar: () => setState(() {})),
        ],
      ]),
      bottomNavigationBar: hay
          ? Material(
              color: C.superficie3,
              elevation: 10,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Esp.s, vertical: Esp.xs),
                  child: Wrap(alignment: WrapAlignment.center, spacing: Esp.xs, children: [
                    TextButton.icon(
                      onPressed: _quitarDeListas,
                      icon: const Icon(Icons.playlist_remove_rounded),
                      label: const Text('Quitar de listas'),
                    ),
                    TextButton.icon(
                      onPressed: () => Caudal.leer(context).quitarSeleccionDeMeGusta(_elegidas),
                      icon: const Icon(Icons.heart_broken_rounded),
                      label: const Text('Quitar de me gusta'),
                    ),
                    if (!kIsWeb)
                      TextButton.icon(
                        onPressed: () => Caudal.leer(context).borrarSeleccionDeDescargas(context, _elegidas),
                        style: TextButton.styleFrom(foregroundColor: C.error),
                        icon: const Icon(Icons.delete_outline_rounded),
                        label: const Text('Borrar del teléfono'),
                      ),
                  ]),
                ),
              ),
            )
          : null,
    );
  }
}

class _Avance extends StatelessWidget {
  const _Avance({required this.b});
  final BuscadorDuplicados b;

  @override
  Widget build(BuildContext context) {
    final escuchando = b.fase == 'Escuchando canciones' && b.total > 0;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(
          child: Text(escuchando ? 'Escuchando ${b.hechas} de ${b.total}…' : (b.fase.isEmpty ? 'Un momento…' : b.fase),
              style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
        TextButton(onPressed: b.cancelar, child: const Text('Detener')),
      ]),
      const SizedBox(height: Esp.xs),
      LinearProgressIndicator(value: escuchando ? b.hechas / b.total : null),
      const SizedBox(height: Esp.xs),
      const Text('Puedes seguir usando Caudal mientras tanto.', style: estiloDetalle),
    ]);
  }
}

String _duracion(Object? s) {
  final n = s is num ? s.toInt() : int.tryParse('${s ?? ''}') ?? 0;
  if (n <= 0) return '';
  return '${n ~/ 60}:${(n % 60).toString().padLeft(2, '0')}';
}

class _Grupo extends StatelessWidget {
  const _Grupo({required this.grupo, required this.marcadas, required this.alCambiar});
  final GrupoVista grupo;
  final Set<String> marcadas;
  final VoidCallback alCambiar;

  @override
  Widget build(BuildContext context) {
    final s = Caudal.leer(context);
    final pistas = [for (final m in grupo.miembros) m.pista];
    return Card(
      margin: const EdgeInsets.fromLTRB(Esp.lado, Esp.s, Esp.lado, 0),
      color: C.superficie,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Esp.xs),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Esp.m, Esp.xs, Esp.m, 0),
            child: Text('Suenan ${(grupo.mejorParecido * 100).round()} % igual',
                style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
          for (final (i, m) in grupo.miembros.indexed)
            InkWell(
              onTap: () => s.reproducirLista(context, pistas, inicio: i),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(0, 2, Esp.m, 2),
                child: Row(children: [
                  Checkbox(
                    value: marcadas.contains(m.clave),
                    onChanged: (v) {
                      v == true ? marcadas.add(m.clave) : marcadas.remove(m.clave);
                      alCambiar();
                    },
                  ),
                  Portada(url: '${m.pista['miniatura'] ?? ''}', lado: 44, radio: 4),
                  const SizedBox(width: Esp.s),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${m.pista['titulo'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: estiloTituloFila),
                      Text(
                        [
                          if ('${m.pista['artista'] ?? ''}'.isNotEmpty) '${m.pista['artista']}',
                          if (_duracion(m.pista['duracion']).isNotEmpty) _duracion(m.pista['duracion']),
                          m.esArchivo ? 'Archivo' : 'Internet',
                          if (!m.conservar) '${(m.parecido * 100).round()} %',
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: estiloDetalle,
                      ),
                      Text(
                        switch (m.accion) {
                          'conservar' => 'Se conserva',
                          'quitar' => 'La misma grabación',
                          _ => 'Otra versión (en vivo, remix…): decides tú',
                        },
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: estiloDetalle.copyWith(
                            color: m.conservar ? C.exito : (m.mismaGrabacion ? C.acento : C.texto2),
                            fontWeight: FontWeight.w700),
                      ),
                    ]),
                  ),
                ]),
              ),
            ),
        ]),
      ),
    );
  }
}
