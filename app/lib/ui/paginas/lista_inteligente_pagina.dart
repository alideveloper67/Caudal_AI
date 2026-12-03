import 'dart:async';

import 'package:flutter/material.dart';

import '../../nucleo/coleccion.dart';
import '../../nucleo/listas_inteligentes.dart';
import '../../nucleo/rasgos_biblioteca.dart';
import '../../nucleo/seleccion.dart';
import '../comunes.dart';
import '../servicios.dart';
import '../tema.dart';
import 'inicio.dart' show espacioInferior;

/// Una lista inteligente abierta: sus canciones de ahora mismo, como una lista normal (suena,
/// se elige, va al DJ desde la barra de selección).
class ListaInteligentePagina extends StatefulWidget {
  const ListaInteligentePagina({super.key, required this.id, this.pares});
  final String id;

  /// Para las pruebas: la biblioteca ya leída.
  final List<(Json, Json)>? pares;

  @override
  State<ListaInteligentePagina> createState() => _ListaInteligentePaginaState();
}

class _ListaInteligentePaginaState extends State<ListaInteligentePagina> {
  Json? _def;
  List<Json> _pistas = const [];
  bool _cargado = false;
  Coleccion? _col;
  SeleccionPistas? _sel;
  Timer? _espera;
  int _vuelta = 0;

  late final ListaSeleccionable _listaSel = ListaSeleccionable(
    visibles: () => _pistas,
    // el orden lo deciden las reglas: aquí solo cambia lo que se ve
    reordenar: (nueva) async {
      if (mounted) setState(() => _pistas = nueva);
    },
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final s = Caudal.leer(context);
      _sel = s.seleccion;
      _col = s.coleccion..addListener(_alCambiar);
      _cargar();
    });
  }

  @override
  void dispose() {
    _espera?.cancel();
    _col?.removeListener(_alCambiar);
    final sel = _sel;
    if (sel != null) Future.microtask(() => sel.salirSiEs(_listaSel));
    super.dispose();
  }

  void _alCambiar() {
    _espera?.cancel();
    _espera = Timer(const Duration(milliseconds: 300), () {
      if (mounted) _cargar();
    });
  }

  Future<void> _cargar() async {
    final col = _col!;
    final vuelta = ++_vuelta;
    final def = await ListasInteligentes(col).una(widget.id);
    if (def == null) {
      if (mounted) Navigator.of(context).maybePop();
      return;
    }
    final pares = widget.pares ?? await biblioteca(col);
    final pistas = [for (final (p, _) in evaluar(def, pares)) p];
    if (!mounted || vuelta != _vuelta) return;
    setState(() {
      _def = def;
      _pistas = pistas;
      _cargado = true;
    });
  }

  Json get _contexto => {'tipo': 'seleccion', 'id': 'inteligente:${widget.id}', 'titulo': _def?['nombre']};

  Future<void> _editar() async {
    final def = _def;
    if (def == null) return;
    await abrirEditorListaInteligente(context, definicion: def, pares: widget.pares);
    if (mounted) _cargar();
  }

  Future<void> _borrar() async {
    final s = Caudal.leer(context);
    final def = _def;
    if (def == null) return;
    final ok = await confirmar(context, 'Borrar la lista inteligente',
        'Se borra «${def['nombre']}» (solo las reglas: tus canciones no se tocan).');
    if (!ok) return;
    final li = ListasInteligentes(s.coleccion);
    await li.borrar(widget.id);
    s.avisar('Lista inteligente borrada', deshacer: () => li.guardar(def));
    if (mounted) Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final def = _def;
    if (!_cargado || def == null) {
      return Scaffold(appBar: AppBar(), body: const Esqueleto(filas: true));
    }
    final s = Caudal.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text('${def['nombre']}', maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(tooltip: 'Editar las reglas', icon: const Icon(Icons.tune_rounded), onPressed: _editar),
          IconButton(tooltip: 'Borrar', icon: const Icon(Icons.delete_outline_rounded), onPressed: _borrar),
        ],
      ),
      body: CustomScrollView(slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.s, Esp.lado, Esp.s),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(Icons.auto_awesome_rounded, size: 18, color: C.acento),
                const SizedBox(width: 6),
                const Expanded(
                  child: Text('Lista inteligente · se actualiza sola',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloDetalle),
                ),
              ]),
              const SizedBox(height: 6),
              Text(describir(def), style: estiloSecundario),
              const SizedBox(height: 4),
              Text('${_pistas.length} ${_pistas.length == 1 ? 'canción' : 'canciones'}', style: estiloDetalle),
              const SizedBox(height: Esp.s),
              Row(children: [
                if (_pistas.isNotEmpty)
                  IconButton(
                    tooltip: 'Seleccionar canciones',
                    icon: const Icon(Icons.checklist_rounded, color: C.texto2),
                    onPressed: () => s.seleccion.entrar(_pistas.first, lista: _listaSel),
                  ),
                const Spacer(),
                IconButton(
                  tooltip: 'Aleatorio',
                  icon: const Icon(Icons.shuffle_rounded, color: C.texto2),
                  onPressed: _pistas.isEmpty
                      ? null
                      : () => s.reproducirLista(context, _pistas, aleatorio: true, contexto: _contexto),
                ),
                BotonPlay(
                  lado: 48,
                  alPulsar: () {
                    if (_pistas.isNotEmpty) s.reproducirLista(context, _pistas, contexto: _contexto, aleatorio: false);
                  },
                ),
              ]),
            ]),
          ),
        ),
        if (_pistas.isEmpty)
          SliverToBoxAdapter(
            child: Vacio(
              icono: Icons.filter_alt_off_rounded,
              titulo: 'Ninguna canción cumple estas reglas',
              texto: 'Cambia las reglas o espera: la lista se llena sola cuando algo encaja.',
              textoAccion: 'Editar las reglas',
              iconoAccion: Icons.tune_rounded,
              alAccion: _editar,
            ),
          ),
        SliverList.builder(
          itemCount: _pistas.length,
          itemBuilder: (_, i) => FilaPista(
            pista: _pistas[i],
            listaSel: _listaSel,
            alPulsar: () => s.reproducirLista(context, _pistas, inicio: i, contexto: _contexto),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: espacioInferior + 16)),
      ]),
    );
  }
}

/// Abre el editor (nueva si [definicion] es null). Devuelve la lista guardada o null.
Future<Json?> abrirEditorListaInteligente(BuildContext context, {Json? definicion, List<(Json, Json)>? pares}) =>
    Navigator.of(context).push<Json>(MaterialPageRoute(
        builder: (_) => EditorListaInteligente(definicion: definicion, pares: pares)));

/// Crear o cambiar las reglas, con la cuenta en vivo de cuántas canciones entran.
class EditorListaInteligente extends StatefulWidget {
  const EditorListaInteligente({super.key, this.definicion, this.pares});
  final Json? definicion;
  final List<(Json, Json)>? pares;

  @override
  State<EditorListaInteligente> createState() => _EditorListaInteligenteState();
}

class _EditorListaInteligenteState extends State<EditorListaInteligente> {
  late Json _def;
  late final TextEditingController _nombre;
  late final TextEditingController _limite;
  List<(Json, Json)>? _pares;
  bool _guardando = false;

  bool get _nueva => widget.definicion == null;

  @override
  void initState() {
    super.initState();
    final base = widget.definicion ?? nuevaListaInteligente();
    _def = {
      ...base,
      'reglas': [for (final r in (base['reglas'] as List? ?? const [])) if (r is Map) Map<String, dynamic>.from(r)],
      'orden': Map<String, dynamic>.from((base['orden'] as Map?) ?? {'campo': 'agregada', 'sentido': 'desc'}),
    };
    _nombre = TextEditingController(text: '${_def['nombre'] ?? ''}');
    final lim = (_def['limite'] as num?)?.toInt() ?? 0;
    _limite = TextEditingController(text: lim > 0 ? '$lim' : '');
    _pares = widget.pares;
    if (_pares == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        final p = await biblioteca(Caudal.leer(context).coleccion);
        if (mounted) setState(() => _pares = p);
      });
    }
  }

  @override
  void dispose() {
    _nombre.dispose();
    _limite.dispose();
    super.dispose();
  }

  List<Json> get _reglas => (_def['reglas'] as List).cast<Json>();

  void _cambiar(VoidCallback f) => setState(f);

  void _usarEjemplo((String, String, List<Json>) e) {
    _cambiar(() {
      _nombre.text = e.$1;
      _def['modo'] = e.$2;
      _def['reglas'] = [for (final r in e.$3) Map<String, dynamic>.from(r)];
    });
  }

  Future<void> _guardar() async {
    final s = Caudal.leer(context);
    final limite = int.tryParse(_limite.text.trim()) ?? 0;
    final def = {..._def, 'nombre': _nombre.text, 'limite': limite < 0 ? 0 : limite};
    setState(() => _guardando = true);
    try {
      final guardada = await ListasInteligentes(s.coleccion).guardar(def);
      if (!mounted) return;
      Navigator.of(context).pop(guardada);
    } on FormatException catch (e) {
      s.avisar(e.message);
      if (mounted) setState(() => _guardando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pares = _pares;
    final cuenta = pares == null ? null : contar(_def, pares);
    final orden = _def['orden'] as Map;
    return Scaffold(
      appBar: AppBar(
        title: Text(_nueva ? 'Nueva lista inteligente' : 'Editar reglas'),
        actions: [
          TextButton(onPressed: _guardando ? null : _guardar, child: const Text('Guardar')),
        ],
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.s, Esp.lado, espacioInferior), children: [
        TextField(
          controller: _nombre,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Nombre', hintText: 'Para entrenar'),
        ),
        if (_nueva) ...[
          const SizedBox(height: Esp.m),
          const Text('Para empezar', style: estiloDetalle),
          const SizedBox(height: Esp.xs),
          Wrap(spacing: Esp.s, runSpacing: Esp.xs, children: [
            for (final e in ejemplosListas()) ActionChip(label: Text(e.$1), onPressed: () => _usarEjemplo(e)),
          ]),
        ],
        const SizedBox(height: Esp.l),
        Row(children: [
          const Flexible(child: Text('Que cumplan', style: TextStyle(fontWeight: FontWeight.w700))),
          const SizedBox(width: Esp.s),
          SegmentedButton<String>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: 'todas', label: Text('todas')),
              ButtonSegment(value: 'alguna', label: Text('alguna')),
            ],
            selected: {'${_def['modo'] ?? 'todas'}'},
            onSelectionChanged: (v) => _cambiar(() => _def['modo'] = v.first),
          ),
        ]),
        const SizedBox(height: Esp.s),
        for (final (i, r) in _reglas.indexed)
          _ReglaEditor(
            key: ObjectKey(r),
            regla: r,
            alCambiar: () => _cambiar(() {}),
            alQuitar: () => _cambiar(() => _reglas.removeAt(i)),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => _cambiar(() => _reglas.add({'campo': 'artista', 'op': 'contiene', 'valor': ''})),
            icon: const Icon(Icons.add_rounded),
            label: const Text('Añadir regla'),
          ),
        ),
        const SizedBox(height: Esp.s),
        Container(
          padding: const EdgeInsets.all(Esp.m),
          decoration: BoxDecoration(color: C.superficie2, borderRadius: BorderRadius.circular(12)),
          child: Row(children: [
            Icon(Icons.library_music_rounded, color: C.acento),
            const SizedBox(width: Esp.s),
            Expanded(
              child: Text(
                cuenta == null
                    ? 'Contando tus canciones…'
                    : cuenta == 1
                        ? 'Entra 1 canción de tu biblioteca'
                        : 'Entran $cuenta canciones de tu biblioteca',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ]),
        ),
        const SizedBox(height: Esp.l),
        const Text('Orden y límite', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: Esp.s),
        DropdownButtonFormField<String>(
          isExpanded: true,
          initialValue: '${orden['campo'] ?? 'agregada'}',
          decoration: const InputDecoration(labelText: 'Ordenar por', isDense: true),
          items: [for (final (c, t) in ordenesListas) DropdownMenuItem(value: c, child: Text(t))],
          onChanged: (v) => _cambiar(() => orden['campo'] = v),
        ),
        const SizedBox(height: Esp.s),
        Row(children: [
          Expanded(
            child: DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: '${orden['sentido'] ?? 'desc'}',
              decoration: const InputDecoration(labelText: 'Sentido', isDense: true),
              items: const [
                DropdownMenuItem(value: 'asc', child: Text('De menos a más')),
                DropdownMenuItem(value: 'desc', child: Text('De más a menos')),
              ],
              onChanged: orden['campo'] == 'azar' ? null : (v) => _cambiar(() => orden['sentido'] = v),
            ),
          ),
          const SizedBox(width: Esp.s),
          SizedBox(
            width: 110,
            child: TextField(
              controller: _limite,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Máximo', hintText: 'Sin límite', isDense: true),
            ),
          ),
        ]),
        const SizedBox(height: Esp.m),
        const Text('Se guarda en este teléfono (no se sincroniza con tu cuenta).', style: estiloDetalle),
      ]),
    );
  }
}

/// Una regla: campo, operador y valor, según el tipo del campo.
class _ReglaEditor extends StatefulWidget {
  const _ReglaEditor({super.key, required this.regla, required this.alCambiar, required this.alQuitar});
  final Json regla;
  final VoidCallback alCambiar;
  final VoidCallback alQuitar;

  @override
  State<_ReglaEditor> createState() => _ReglaEditorState();
}

class _ReglaEditorState extends State<_ReglaEditor> {
  late final TextEditingController _a;
  late final TextEditingController _b;

  Json get r => widget.regla;
  String get _tipo => camposListas['${r['campo']}']?.$2 ?? 'texto';

  @override
  void initState() {
    super.initState();
    final v = r['valor'];
    if (v is List && v.length == 2) {
      _a = TextEditingController(text: '${v[0] ?? ''}');
      _b = TextEditingController(text: '${v[1] ?? ''}');
    } else {
      _a = TextEditingController(text: v == null || v is bool ? '' : '$v');
      _b = TextEditingController();
    }
  }

  @override
  void dispose() {
    _a.dispose();
    _b.dispose();
    super.dispose();
  }

  void _ponerCampo(String campo) {
    final tipo = camposListas[campo]!.$2;
    r['campo'] = campo;
    r['op'] = operadores[tipo]!.first.$1;
    r['valor'] = switch (tipo) {
      'bool' => true,
      'opcion' => opcionesDe(campo).first.$1,
      _ => '',
    };
    _a.text = '';
    _b.text = '';
    widget.alCambiar();
  }

  void _ponerTexto() {
    if (_tipo == 'numero' && r['op'] == 'entre') {
      r['valor'] = [_num(_a.text), _num(_b.text)];
    } else if (_tipo == 'numero' || _tipo == 'dias') {
      r['valor'] = _num(_a.text);
    } else {
      r['valor'] = _a.text;
    }
    widget.alCambiar();
  }

  static Object? _num(String t) {
    final x = num.tryParse(t.trim().replaceAll(',', '.'));
    return x ?? t.trim();
  }

  @override
  Widget build(BuildContext context) {
    final tipo = _tipo;
    final ops = operadores[tipo]!;
    final campo = '${r['campo']}';
    final unidad = switch (campo) {
      'energia' => '%',
      'duracion' => 'min',
      'bpm' => 'BPM',
      _ => tipo == 'dias' ? 'días' : '',
    };
    Widget valor;
    if (tipo == 'bool') {
      valor = DropdownButtonFormField<bool>(
        key: ValueKey('v|$campo'),
        isExpanded: true,
        initialValue: r['valor'] != false,
        decoration: const InputDecoration(isDense: true),
        items: const [
          DropdownMenuItem(value: true, child: Text('sí')),
          DropdownMenuItem(value: false, child: Text('no')),
        ],
        onChanged: (v) {
          r['valor'] = v;
          widget.alCambiar();
        },
      );
    } else if (tipo == 'opcion') {
      final opciones = opcionesDe(campo);
      final actual = '${r['valor'] ?? ''}';
      valor = DropdownButtonFormField<String>(
        key: ValueKey('v|$campo'),
        isExpanded: true,
        initialValue: opciones.any((o) => o.$1 == actual) ? actual : opciones.first.$1,
        decoration: const InputDecoration(isDense: true),
        items: [
          for (final (v, t) in opciones)
            DropdownMenuItem(value: v, child: Text(t, maxLines: 1, overflow: TextOverflow.ellipsis)),
        ],
        onChanged: (v) {
          r['valor'] = v;
          widget.alCambiar();
        },
      );
    } else if (tipo == 'dias' && r['op'] == 'nunca') {
      valor = const SizedBox.shrink();
    } else if (tipo == 'numero' && r['op'] == 'entre') {
      valor = Row(children: [
        Expanded(child: _campoTexto(_a, 'desde', numero: true)),
        const Padding(padding: EdgeInsets.symmetric(horizontal: 6), child: Text('y')),
        Expanded(child: _campoTexto(_b, 'hasta', numero: true)),
        if (unidad.isNotEmpty) Padding(padding: const EdgeInsets.only(left: 6), child: Text(unidad, style: estiloDetalle)),
      ]);
    } else {
      final numero = tipo == 'numero' || tipo == 'dias';
      valor = Row(children: [
        Expanded(child: _campoTexto(_a, numero ? '0' : 'escribe…', numero: numero)),
        if (unidad.isNotEmpty) Padding(padding: const EdgeInsets.only(left: 6), child: Text(unidad, style: estiloDetalle)),
      ]);
    }
    return Card(
      margin: const EdgeInsets.only(bottom: Esp.s),
      color: C.superficie,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Esp.m, Esp.xs, Esp.xs, Esp.m),
        child: Column(children: [
          Row(children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: campo,
                decoration: const InputDecoration(isDense: true, border: InputBorder.none),
                items: [
                  for (final c in ordenCampos)
                    DropdownMenuItem(value: c, child: Text(camposListas[c]!.$1, maxLines: 1, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) {
                  if (v != null && v != campo) _ponerCampo(v);
                },
              ),
            ),
            IconButton(tooltip: 'Quitar la regla', icon: const Icon(Icons.close_rounded, size: 20), onPressed: widget.alQuitar),
          ]),
          Row(children: [
            Flexible(
              flex: 4,
              child: DropdownButtonFormField<String>(
                key: ValueKey('op|$campo'),
                isExpanded: true,
                initialValue: ops.any((o) => o.$1 == r['op']) ? '${r['op']}' : ops.first.$1,
                decoration: const InputDecoration(isDense: true),
                items: [
                  for (final (o, t) in ops) DropdownMenuItem(value: o, child: Text(t, maxLines: 1, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) {
                  r['op'] = v;
                  if (tipo == 'bool' || tipo == 'opcion') {
                    widget.alCambiar();
                  } else {
                    _ponerTexto();
                  }
                },
              ),
            ),
            const SizedBox(width: Esp.s),
            Flexible(flex: 5, child: valor),
            const SizedBox(width: Esp.s),
          ]),
        ]),
      ),
    );
  }

  Widget _campoTexto(TextEditingController c, String pista, {bool numero = false}) => TextField(
        controller: c,
        keyboardType: numero ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
        decoration: InputDecoration(hintText: pista, isDense: true),
        onChanged: (_) => _ponerTexto(),
      );
}
