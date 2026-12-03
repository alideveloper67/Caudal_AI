import 'package:flutter/material.dart';

import '../../nucleo/busqueda_animo.dart';
import '../../nucleo/coleccion.dart';
import '../../nucleo/rasgos_biblioteca.dart';
import '../../nucleo/recomendador.dart';
import '../../nucleo/seleccion.dart';
import '../comunes.dart';
import '../servicios.dart';
import '../tema.dart';
import 'inicio.dart' show espacioInferior;

/// «Por ánimo» en Buscar: lo que se entendió de la frase y tu música ordenada por lo bien que
/// encaja, con el porqué de cada una. Todo sale de tu biblioteca, sin internet; aparte, se pueden
/// descubrir canciones nuevas con ese ánimo.
class BusquedaAnimoVista extends StatefulWidget {
  const BusquedaAnimoVista({super.key, required this.frase, this.alElegirFrase, this.pares});
  final String frase;
  final ValueChanged<String>? alElegirFrase;

  /// Para las pruebas: la biblioteca ya leída.
  final List<(Json, Json)>? pares;

  @override
  State<BusquedaAnimoVista> createState() => _BusquedaAnimoVistaState();
}

class _BusquedaAnimoVistaState extends State<BusquedaAnimoVista> {
  Objetivo? _objetivo;
  List<ResultadoAnimo> _resultados = const [];
  List<Json> _pistas = const [];
  bool _cargado = false;
  List<Json>? _nuevas;
  bool _buscandoNuevas = false;
  SeleccionPistas? _sel;

  late final ListaSeleccionable _listaSel = ListaSeleccionable(
    visibles: () => _pistas,
    reordenar: (nueva) async {
      if (mounted) setState(() => _pistas = nueva);
    },
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _sel = Caudal.leer(context).seleccion;
      _cargar();
    });
  }

  @override
  void dispose() {
    final sel = _sel;
    if (sel != null) Future.microtask(() => sel.salirSiEs(_listaSel));
    super.dispose();
  }

  Future<void> _cargar() async {
    final col = Caudal.leer(context).coleccion;
    final pares = widget.pares ?? await biblioteca(col);
    final (obj, res) = buscarPorAnimo(widget.frase, pares);
    if (!mounted) return;
    setState(() {
      _objetivo = obj;
      _resultados = res;
      _pistas = [for (final r in res) r.pista];
      _cargado = true;
    });
  }

  /// Canciones nuevas parecidas a las que mejor encajan, sin las que el ánimo pide evitar.
  Future<void> _descubrir() async {
    final obj = _objetivo;
    if (obj == null || _buscandoNuevas) return;
    final s = Caudal.leer(context);
    setState(() => _buscandoNuevas = true);
    final tuyas = {for (final p in _pistas) '${p['clave']}'};
    final vistas = <String>{};
    final nuevas = <Json>[];
    try {
      for (final semilla in _pistas.take(3)) {
        final d = await Recomendador.similares(s.coleccion, semilla);
        for (final e in (d['pistas'] is List ? d['pistas'] as List : const [])) {
          if (e is! Map) continue;
          final p = Map<String, dynamic>.from(e);
          final c = '${p['clave'] ?? p['video_id'] ?? ''}';
          if (c.isEmpty || tuyas.contains(c) || !vistas.add(c)) continue;
          if (encajaPistaNueva(obj, p)) nuevas.add(p);
        }
        if (nuevas.length >= 30) break;
      }
    } catch (_) {
      if (mounted) s.avisar('Sin conexión: no pude buscar canciones nuevas ahora.');
    }
    if (!mounted) return;
    setState(() {
      _nuevas = nuevas;
      _buscandoNuevas = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_cargado) return const Esqueleto(filas: true);
    final s = Caudal.leer(context);
    final obj = _objetivo!;
    if (obj.vacio) {
      return ListView(padding: const EdgeInsets.only(bottom: espacioInferior), children: [
        const Vacio(
          icono: Icons.mood_rounded,
          titulo: 'No entendí qué ánimo buscas',
          texto: 'Prueba con cómo te sientes, el momento o lo que estás haciendo.',
        ),
        _Ejemplos(alElegir: widget.alElegirFrase),
      ]);
    }
    final explicacion = obj.explicacion();
    final porClave = {for (final r in _resultados) '${r.pista['clave']}': r};
    return ListView(padding: const EdgeInsets.only(top: 4, bottom: espacioInferior), children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.xs, Esp.lado, Esp.xs),
        child: Wrap(spacing: Esp.s, runSpacing: Esp.xs, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Chip(
            avatar: Icon(Icons.auto_awesome_rounded, size: 18, color: C.acento),
            label: Text(explicacion, maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
        ]),
      ),
      if (obj.etiquetas.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(Esp.lado, 0, Esp.lado, Esp.s),
          child: Text('Entendí: ${obj.etiquetas.join(', ')}', style: estiloDetalle),
        ),
      if (_pistas.isEmpty)
        const Vacio(
          icono: Icons.library_music_outlined,
          titulo: 'Nada de tu música encaja todavía',
          texto: 'Guarda o descarga canciones; con su tempo medido por el DJ se ordenan mejor.',
        )
      else ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(Esp.lado, 0, Esp.s, 0),
          child: Row(children: [
            Expanded(
              child: Text('${_pistas.length} de tu música', style: estiloTituloSeccion.copyWith(fontSize: 18)),
            ),
            IconButton(
              tooltip: 'Seleccionar canciones',
              icon: const Icon(Icons.checklist_rounded, color: C.texto2),
              onPressed: () => s.seleccion.entrar(_pistas.first, lista: _listaSel),
            ),
            BotonPlay(
              lado: 44,
              alPulsar: () => s.reproducirLista(context, _pistas,
                  contexto: {'tipo': 'seleccion', 'id': 'animo', 'titulo': widget.frase}),
            ),
          ]),
        ),
        for (final (i, p) in _pistas.indexed)
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            FilaPista(
              pista: p,
              listaSel: _listaSel,
              alPulsar: () => s.reproducirLista(context, _pistas,
                  inicio: i, contexto: {'tipo': 'seleccion', 'id': 'animo', 'titulo': widget.frase}),
            ),
            if (porClave['${p['clave']}'] case final r?)
              Padding(
                padding: const EdgeInsets.fromLTRB(Esp.lado + 60, 0, Esp.lado, 6),
                child: Text(
                  [
                    'Encaja ${(r.puntos * 100).round()} %',
                    ...r.motivos,
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: estiloDetalle,
                ),
              ),
          ]),
      ],
      const SizedBox(height: Esp.l),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: Esp.lado),
        child: OutlinedButton.icon(
          onPressed: _buscandoNuevas || _pistas.isEmpty ? null : _descubrir,
          icon: _buscandoNuevas
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.explore_rounded),
          label: const Text('Descubrir nuevas con este ánimo'),
        ),
      ),
      if (_nuevas != null) ...[
        const SizedBox(height: Esp.m),
        if (_nuevas!.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: Esp.lado),
            child: Text('No encontré canciones nuevas que encajen.', style: estiloSecundario),
          )
        else ...[
          const Padding(
            padding: EdgeInsets.fromLTRB(Esp.lado, 0, Esp.lado, Esp.xs),
            child: Text('Nuevas para ti', style: estiloTituloSeccion),
          ),
          for (final (i, p) in _nuevas!.indexed)
            FilaPista(
              pista: p,
              alPulsar: () => s.reproducirLista(context, _nuevas!,
                  inicio: i, contexto: {'tipo': 'seleccion', 'id': 'animo_nuevas', 'titulo': widget.frase}),
            ),
        ],
      ],
    ]);
  }
}

class _Ejemplos extends StatelessWidget {
  const _Ejemplos({this.alElegir});
  final ValueChanged<String>? alElegir;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: Esp.lado),
        child: Wrap(spacing: Esp.s, runSpacing: Esp.s, children: [
          for (final f in ejemplosAnimo)
            ActionChip(label: Text(f), onPressed: alElegir == null ? null : () => alElegir!(f)),
        ]),
      );
}
