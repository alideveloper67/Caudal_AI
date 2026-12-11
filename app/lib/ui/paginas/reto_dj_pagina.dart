import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../../nucleo/reto_dj.dart';
import '../../nucleo/set_grabado.dart';
import '../../nucleo/social.dart' show MiModeracion, ModuloModeracion, Subida;
import '../comunes.dart';
import '../servicios.dart';
import '../tema.dart';
import 'perfil_comun.dart';
import 'platos_pagina.dart';

/// «Reto de DJ» de la semana: 5 canciones obligatorias; grabas un set con ellas en los Platos, lo
/// subes a la Comunidad y lo inscribes aquí. La gente vota (hasta 3 sets) y el lunes se reparten
/// las insignias de oro, plata y bronce. Las semanas se crean solas.
class RetoDjPagina extends StatefulWidget {
  const RetoDjPagina({super.key, this.api, this.setsGrabados, this.lunes, this.moderacion});

  /// Para las pruebas (en la app se usa la sesión de la cuenta).
  final RetoDjApi? api;
  final Future<List<(String, SetGrabado)>> Function()? setsGrabados;

  /// Ver una semana pasada (aaaa-mm-dd del lunes) en vez de la actual.
  final String? lunes;

  /// Para las pruebas: qué puede moderar la cuenta (en la app se pregunta a la base).
  final Future<MiModeracion> Function()? moderacion;

  @override
  State<RetoDjPagina> createState() => _RetoDjPaginaState();
}

class _RetoDjPaginaState extends State<RetoDjPagina> {
  RetoDjApi? _api;
  SemanaReto? _semana;
  List<ResumenSemanaReto> _historia = const [];
  String? _error;
  bool _cargando = true;
  final Set<int> _votando = {};

  /// Módulo «Retos DJ» de la moderación de Caudal: puede ocultar sets.
  bool _moderoRetos = false;

  /// Sets que ocultó esta persona en esta visita (se ven al momento, antes de recargar). Los ocultos de
  /// antes llegan del servidor en `SemanaReto.ocultos` (solo a quien modera retos).
  final List<SetReto> _ocultados = [];

  /// Todos los ocultos que se pueden devolver: los del servidor más los de esta visita, sin repetir.
  List<SetReto> get _todosOcultos {
    final enRanking = {for (final x in _semana?.sets ?? const <SetReto>[]) x.id};
    final vistos = <int>{};
    return [
      for (final x in [...?_semana?.ocultos, ..._ocultados])
        if (!enRanking.contains(x.id) && vistos.add(x.id)) x,
    ];
  }
  final Set<int> _moderando = {};

  bool get _pasada => widget.lunes != null;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_api != null) return;
    _api = widget.api;
    if (_api == null) {
      final sesion = Caudal.leer(context).cuenta.sesion;
      if (sesion != null && sesion.acceso.isNotEmpty) _api = RetoDjApi.de(sesion);
    }
    Future.microtask(_cargar);
    Future.microtask(_mirarModeracion);
  }

  Future<void> _mirarModeracion() async {
    try {
      final f = widget.moderacion ?? (mounted ? socialDe(context)?.miModeracion : null);
      if (f == null) return;
      final m = await f();
      if (mounted && m.tiene(ModuloModeracion.retos)) setState(() => _moderoRetos = true);
    } catch (_) {}
  }

  Future<void> _ocultarSet(SetReto x) async {
    final api = _api;
    if (api == null || _moderando.contains(x.id)) return;
    if (!await confirmar(context, 'Ocultar este set',
        '«${x.titulo}» de ${x.autor.visible} sale del reto: nadie más lo verá en el ranking ni podrá votarlo, y no '
        'entra en las insignias. Su autor lo sigue viendo. La canción sigue en la Comunidad.',
        si: 'Ocultar set')) {
      return;
    }
    setState(() => _moderando.add(x.id));
    try {
      final s = await api.ocultarSet(x.id);
      if (!mounted) return;
      setState(() {
        if (s != null) _semana = s;
        _ocultados.removeWhere((o) => o.id == x.id);
        _ocultados.add(x);
      });
      _avisar('Set oculto: ya no sale en el reto.');
    } catch (e) {
      if (mounted) _avisar(mensajeErrorReto(e));
    }
    if (mounted) setState(() => _moderando.remove(x.id));
  }

  Future<void> _mostrarSet(SetReto x) async {
    final api = _api;
    if (api == null || _moderando.contains(x.id)) return;
    setState(() => _moderando.add(x.id));
    try {
      final s = await api.ocultarSet(x.id, oculto: false);
      if (!mounted) return;
      setState(() {
        if (s != null) _semana = s;
        _ocultados.removeWhere((o) => o.id == x.id);
      });
      _avisar('El set vuelve a estar en el reto.');
    } catch (e) {
      if (mounted) _avisar(mensajeErrorReto(e));
    }
    if (mounted) setState(() => _moderando.remove(x.id));
  }

  Future<void> _cargar() async {
    if (!mounted) return;
    final api = _api;
    if (api == null) {
      setState(() => _cargando = false);
      return;
    }
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      final s = _pasada ? await api.semana(widget.lunes!) : await api.actual();
      List<ResumenSemanaReto> h = const [];
      if (!_pasada) {
        try {
          h = await api.semanas(cuantas: 8);
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _semana = s;
        _historia = h.where((x) => x.semana != s?.semana).toList();
      });
    } catch (e) {
      if (mounted) setState(() => _error = mensajeErrorReto(e));
    }
    if (mounted) setState(() => _cargando = false);
  }

  void _avisar(String t) {
    try {
      Caudal.leer(context).avisar(t);
    } catch (_) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t)));
    }
  }

  Future<void> _hacer(Future<SemanaReto?> Function() f, {String? bien}) async {
    try {
      final s = await f();
      if (!mounted) return;
      if (s != null) setState(() => _semana = s);
      if (bien != null) _avisar(bien);
    } catch (e) {
      if (mounted) _avisar(mensajeErrorReto(e));
    }
  }

  Future<void> _votar(SetReto x) async {
    if (_votando.contains(x.id)) return;
    setState(() => _votando.add(x.id));
    await _hacer(() => _api!.votar(x.id, !x.vote));
    if (mounted) setState(() => _votando.remove(x.id));
  }

  Future<void> _escucharSet(SetReto x) async {
    final sub = x.subida;
    if (sub == null || sub.ruta.isEmpty) {
      _avisar('Este set todavía no tiene audio disponible.');
      return;
    }
    await reproducirSubida(context, socialDe(context), [sub], 0);
  }

  Future<void> _escucharLas5() async {
    final s = _semana;
    if (s == null || s.canciones.isEmpty) return;
    await Caudal.leer(context).reproducirLista(context, [for (final c in s.canciones) c.comoPista()],
        contexto: {'tipo': 'cola', 'id': '', 'titulo': 'Reto de DJ'});
  }

  Future<List<(String, SetGrabado)>> _setsGrabados() async {
    if (widget.setsGrabados != null) return widget.setsGrabados!();
    if (kIsWeb) return const [];
    try {
      final docs = await getApplicationDocumentsDirectory();
      return await setsGrabadosEn(Directory('${docs.path}/Platos'));
    } catch (_) {
      return const [];
    }
  }

  Future<void> _participar() async {
    final s = _semana;
    final api = _api;
    if (s == null || api == null) return;
    List<Subida> mias;
    try {
      mias = await api.misSets();
    } catch (e) {
      _avisar(mensajeErrorReto(e));
      return;
    }
    final grabados = await _setsGrabados();
    if (!mounted) return;
    final r = await showModalBottomSheet<SemanaReto?>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: C.panel,
      builder: (_) => HojaParticiparReto(semana: s, mias: mias, grabados: grabados, api: api),
    );
    if (r != null && mounted) {
      setState(() => _semana = r);
      _avisar('¡Tu set está en el reto! Comparte la semana para que lo voten.');
    }
  }

  Future<void> _retirar() async {
    if (!await confirmar(context, 'Retirar mi set', 'Tu set sale del reto de esta semana y pierde sus votos. '
        'La canción sigue en la Comunidad.', si: 'Retirar')) {
      return;
    }
    await _hacer(() => _api!.retirar(), bien: 'Tu set salió del reto.');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: C.fondo,
        appBar: AppBar(title: Text(_pasada ? 'Reto de la semana ${_fecha(widget.lunes!)}' : 'Reto de DJ'),
            backgroundColor: C.fondo),
        body: _cuerpo(),
      );

  Widget _cuerpo() {
    if (_api == null && !_cargando) {
      return const Vacio(icono: Icons.lock_outline_rounded, titulo: 'Entra con tu cuenta',
          texto: 'El reto de DJ es parte de la Comunidad: necesitas tu cuenta para participar y votar.');
    }
    if (_cargando && _semana == null) return const Esqueleto(filas: true);
    if (_error != null && _semana == null) {
      return Vacio(icono: Icons.cloud_off_rounded, titulo: 'No pudimos abrir el reto', texto: _error!,
          error: true, alAccion: _cargar);
    }
    final s = _semana;
    if (s == null || !s.existe) {
      return Vacio(
        icono: Icons.hourglass_empty_rounded,
        titulo: 'El reto de esta semana aún no está listo',
        texto: 'Se arma solo con las canciones que más gustan en la Comunidad. Vuelve en un rato.',
        alAccion: _cargar,
      );
    }
    return RefreshIndicator(
      onRefresh: _cargar,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
        children: [
          Text(s.abierto ? 'Semana del ${_fecha(s.semana)}' : 'Semana del ${_fecha(s.semana)} · terminó',
              style: estiloTituloPagina),
          const SizedBox(height: 4),
          Text(
              [
                s.textoTiempo,
                s.participantes == 1 ? '1 set' : '${s.participantes} sets',
                if (s.abierto) s.votosLibres == 1 ? 'te queda 1 voto' : 'te quedan ${s.votosLibres} votos',
              ].join(' · '),
              style: estiloSecundario),
          const SizedBox(height: 14),
          if (s.abierto)
            const Text('Graba un set en los Platos que use estas 5 canciones, súbelo a la Comunidad e inscríbelo. '
                'Gana el que más votos junte.', style: estiloSecundario),
          const SizedBox(height: 12),
          Row(children: [
            const Expanded(child: Text('Las 5 canciones', style: estiloTituloSeccion)),
            TextButton.icon(onPressed: _escucharLas5, icon: const Icon(Icons.play_arrow_rounded), label: const Text('Escuchar')),
          ]),
          for (final (i, c) in s.canciones.indexed)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Portada(url: c.miniatura, lado: 44, radio: 8),
              title: Text('${i + 1}. ${c.titulo}', maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: c.artista.isEmpty ? null : Text(c.artista, maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
              onTap: () => Caudal.leer(context).reproducirPista(context, c.comoPista()),
            ),
          if (s.insignias.isNotEmpty) ...[
            const SizedBox(height: 16),
            const Text('Insignias de la semana', style: estiloTituloSeccion),
            const SizedBox(height: 6),
            for (final i in s.insignias)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: _Medalla(puesto: i.puesto),
                title: Text('${nombreInsignia(i.puesto)} · ${i.autor.visible}'),
                subtitle: Text('${i.titulo} · ${i.votos == 1 ? '1 voto' : '${i.votos} votos'}', style: estiloSecundario),
              ),
          ],
          if (s.abierto) ...[
            const SizedBox(height: 16),
            const Text('Tu set', style: estiloTituloSeccion),
            const SizedBox(height: 6),
            if (s.miSet == null) ...[
              const Text('Todavía no participas esta semana.', style: estiloSecundario),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                FilledButton.icon(onPressed: _participar, icon: const Icon(Icons.emoji_events_rounded),
                    label: const Text('Participar con mi set')),
                OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PlatosPagina())),
                  icon: const Icon(Icons.album_outlined),
                  label: const Text('Grabar en los Platos'),
                ),
              ]),
            ] else ...[
              _FilaSet(set: s.miSet!, alEscuchar: () => _escucharSet(s.miSet!)),
              if (s.miSet!.enRevision)
                const Text('Tu canción aún está en revisión: los demás la verán cuando se publique.', style: estiloSecundario),
              Wrap(spacing: 8, children: [
                TextButton(onPressed: _participar, child: const Text('Cambiar de set')),
                TextButton(onPressed: _retirar, child: const Text('Retirar')),
              ]),
            ],
          ],
          const SizedBox(height: 16),
          Text(s.abierto ? 'Ranking' : 'Resultado', style: estiloTituloSeccion),
          const SizedBox(height: 6),
          if (s.sets.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('Nadie se inscribió todavía. ¡Sé el primero!', style: estiloSecundario),
            )
          else
            for (final x in s.sets)
              _FilaSet(
                set: x,
                alEscuchar: () => _escucharSet(x),
                alVotar: !s.abierto || x.mio || (!x.vote && s.votosLibres == 0) || _votando.contains(x.id) ? null : () => _votar(x),
                alOcultar: _moderoRetos && !_moderando.contains(x.id) ? () => _ocultarSet(x) : null,
              ),
          if (_moderoRetos && _todosOcultos.isNotEmpty) ...[
            const SizedBox(height: 16),
            const Text('Sets ocultos', style: estiloTituloSeccion),
            const Text('Ya no salen en el reto. Si fue un error, puedes devolverlos.', style: estiloSecundario),
            const SizedBox(height: 6),
            for (final x in _todosOcultos)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.visibility_off_rounded),
                title: Text(x.titulo, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(x.autor.visible, maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
                trailing: TextButton(
                  onPressed: _moderando.contains(x.id) ? null : () => _mostrarSet(x),
                  child: const Text('Volver a mostrar'),
                ),
              ),
          ],
          if (_historia.isNotEmpty) ...[
            const SizedBox(height: 20),
            const Text('Semanas anteriores', style: estiloTituloSeccion),
            const SizedBox(height: 6),
            for (final h in _historia)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.history_rounded),
                title: Text('Semana del ${_fecha(h.semana)}'),
                subtitle: Text(
                    h.ganador == null
                        ? (h.participantes == 0 ? 'Nadie participó' : '${h.participantes} sets · sin ganador')
                        : 'Ganó ${h.ganador!.autor.visible} · ${h.participantes} sets',
                    style: estiloSecundario),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => RetoDjPagina(api: _api, setsGrabados: widget.setsGrabados, lunes: h.semana,
                        moderacion: widget.moderacion))),
              ),
          ],
        ],
      ),
    );
  }
}

const _meses = ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre',
  'noviembre', 'diciembre'];

/// «2026-11-30» → «30 de noviembre».
String _fecha(String iso) {
  final d = DateTime.tryParse(iso);
  return d == null ? iso : '${d.day} de ${_meses[d.month - 1]}';
}

class _Medalla extends StatelessWidget {
  const _Medalla({required this.puesto});
  final int puesto;

  @override
  Widget build(BuildContext context) {
    final color = switch (puesto) {
      1 => const Color(0xFFE8B931),
      2 => const Color(0xFFB8C2CC),
      3 => const Color(0xFFCD7F4A),
      _ => C.texto3,
    };
    return CircleAvatar(
      radius: 18,
      backgroundColor: color.withValues(alpha: 0.2),
      child: puesto >= 1 && puesto <= 3
          ? Icon(Icons.emoji_events_rounded, color: color, semanticLabel: nombreInsignia(puesto))
          : Text('$puesto', style: const TextStyle(fontWeight: FontWeight.w800)),
    );
  }
}

class _FilaSet extends StatelessWidget {
  const _FilaSet({required this.set, required this.alEscuchar, this.alVotar, this.alOcultar});
  final SetReto set;
  final VoidCallback alEscuchar;
  final VoidCallback? alVotar;

  /// Solo para quien modera los retos.
  final VoidCallback? alOcultar;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(children: [
          _Medalla(puesto: set.puesto ?? 0),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(set.titulo, maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloTituloFila),
              Text(set.mio ? 'Tu set' : set.autor.visible, maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSubTarjeta),
            ]),
          ),
          IconButton(tooltip: 'Escuchar', onPressed: alEscuchar, icon: const Icon(Icons.play_circle_outline_rounded)),
          TextButton.icon(
            onPressed: alVotar,
            icon: Icon(set.vote ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                color: set.vote ? C.acento : null, semanticLabel: set.vote ? 'Quitar mi voto' : 'Votar'),
            label: Text('${set.votos}'),
          ),
          if (alOcultar != null)
            PopupMenuButton<String>(
              tooltip: 'Moderar este set',
              onSelected: (_) => alOcultar!(),
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'ocultar',
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.visibility_off_rounded),
                    title: Text('Ocultar set'),
                  ),
                ),
              ],
            ),
        ]),
      );
}

/// Elegir cuál de tus canciones subidas esta semana es el set, y marcar las 5 que usa.
class HojaParticiparReto extends StatefulWidget {
  const HojaParticiparReto({super.key, required this.semana, required this.mias, required this.grabados, required this.api});
  final SemanaReto semana;
  final List<Subida> mias;
  final List<(String, SetGrabado)> grabados;
  final RetoDjApi api;

  @override
  State<HojaParticiparReto> createState() => _HojaParticiparRetoState();
}

class _HojaParticiparRetoState extends State<HojaParticiparReto> {
  String? _subida;
  final _titulo = TextEditingController();
  late final Set<String> _temas;
  String _deDonde = '';
  bool _mandando = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _subida = widget.mias.isEmpty ? null : widget.mias.first.id;
    _titulo.text = widget.mias.isEmpty ? '' : widget.mias.first.tituloVisible;
    // se marcan solas las que aparecen en tu set grabado más reciente que use alguna
    final ids = widget.semana.videoIds;
    _temas = {};
    for (final (ruta, set) in widget.grabados) {
      final usadas = cancionesDelRetoEnSet(set, ids);
      if (usadas.isNotEmpty) {
        _temas.addAll(usadas);
        _deDonde = ruta.split(RegExp(r'[\\/]')).last.replaceAll('.set_grabado.json', '');
        break;
      }
    }
  }

  @override
  void dispose() {
    _titulo.dispose();
    super.dispose();
  }

  Future<void> _mandar() async {
    final id = _subida;
    if (id == null) return;
    setState(() {
      _mandando = true;
      _error = null;
    });
    try {
      final r = await widget.api.participar(id, _temas, titulo: _titulo.text);
      if (mounted) Navigator.of(context).pop(r);
    } catch (e) {
      if (mounted) setState(() => _error = mensajeErrorReto(e));
    }
    if (mounted) setState(() => _mandando = false);
  }

  @override
  Widget build(BuildContext context) {
    final todas = _temas.length == widget.semana.canciones.length && widget.semana.canciones.isNotEmpty;
    return Padding(
      padding: EdgeInsets.fromLTRB(18, 0, 18, 18 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Participar en el reto', style: estiloTituloSeccion),
          const SizedBox(height: 10),
          if (widget.mias.isEmpty) ...[
            const Text('Primero sube tu set a la Comunidad: grábalo en los Platos y, al terminar, toca «Compartir en '
                'la Comunidad». Solo valen las canciones subidas esta semana.', style: estiloSecundario),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () {
                Navigator.of(context).pop();
                Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PlatosPagina()));
              },
              icon: const Icon(Icons.album_outlined),
              label: const Text('Ir a los Platos'),
            ),
          ] else ...[
            const Text('¿Cuál es tu set?', style: TextStyle(fontWeight: FontWeight.w700)),
            RadioGroup<String>(
              groupValue: _subida,
              onChanged: (v) => setState(() {
                _subida = v;
                final s = widget.mias.where((x) => x.id == v).firstOrNull;
                if (s != null) _titulo.text = s.tituloVisible;
              }),
              child: Column(children: [
                for (final s in widget.mias)
                  RadioListTile<String>(
                    contentPadding: EdgeInsets.zero,
                    value: s.id,
                    title: Text(s.tituloVisible, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(s.publicada ? 'Publicada' : 'En revisión', style: estiloSecundario),
                  ),
              ]),
            ),
            TextField(
              controller: _titulo,
              maxLength: 80,
              decoration: const InputDecoration(labelText: 'Nombre del set en el reto', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 6),
            const Text('Marca las 5 canciones que suenan en tu set', style: TextStyle(fontWeight: FontWeight.w700)),
            if (_deDonde.isNotEmpty)
              Text('Marcamos las que encontramos en tu set grabado «$_deDonde».', style: estiloSecundario),
            for (final c in widget.semana.canciones)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _temas.contains(c.videoId),
                onChanged: (v) => setState(() => v == true ? _temas.add(c.videoId) : _temas.remove(c.videoId)),
                title: Text(c.titulo, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: c.artista.isEmpty ? null : Text(c.artista, style: estiloSecundario),
              ),
            if (!todas)
              const Text('Tu set tiene que usar las 5 para entrar al reto.', style: estiloSecundario),
            if (_error != null)
              Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: C.error))),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _mandando || _subida == null || !todas ? null : _mandar,
              icon: const Icon(Icons.emoji_events_rounded),
              label: Text(_mandando ? 'Inscribiendo…' : 'Inscribir mi set'),
            ),
          ],
        ]),
      ),
    );
  }
}
