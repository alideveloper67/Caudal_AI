// El mural del perfil: canciones dedicadas que dejan los amigos (canción + mensaje corto). El dueño
// borra la que quiera y puede cerrarlo; cualquiera que lo ve puede reportar. Las reglas (solo amigos,
// bloqueos, menores, topes) las pone el servidor: supabase/perfil_social.sql.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../nucleo/perfil_social.dart';
import '../../nucleo/social.dart';
import '../comunes.dart';
import '../premium/elegir_cancion.dart';
import '../servicios.dart';
import '../tema.dart';
import 'perfil_comun.dart';
import 'perfil_social_ui.dart' show haceCuanto;

/// Dejar una canción en el mural de [usuario]. Devuelve true si se dejó.
Future<bool> dedicarEnMural(BuildContext context, PerfilSocialApi api,
    {required String usuario, required String nombre, bool cumple = false}) async {
  final r = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: C.panel,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
    builder: (_) => _HojaDedicar(api: api, usuario: usuario, nombre: nombre, cumple: cumple),
  );
  return r == true;
}

class _HojaDedicar extends StatefulWidget {
  const _HojaDedicar({required this.api, required this.usuario, required this.nombre, required this.cumple});
  final PerfilSocialApi api;
  final String usuario;
  final String nombre;
  final bool cumple;

  @override
  State<_HojaDedicar> createState() => _HojaDedicarState();
}

class _HojaDedicarState extends State<_HojaDedicar> {
  CancionFav? _c;
  late final _mensaje = TextEditingController(text: widget.cumple ? '¡Feliz cumple! 🎂' : '');
  bool _ocupado = false;
  String? _error;

  @override
  void dispose() {
    _mensaje.dispose();
    super.dispose();
  }

  Future<void> _elegir() async {
    final p = await elegirCancion(context, titulo: 'Una canción para ${widget.nombre}');
    if (p == null || !mounted) return;
    if (!esCancionEnLinea(p)) {
      setState(() => _error = 'Elige una canción del buscador: las de tu teléfono no las puede escuchar nadie más.');
      return;
    }
    setState(() {
      _c = CancionFav.dePista(p);
      _error = null;
    });
  }

  Future<void> _dejar() async {
    final c = _c;
    if (c == null || _ocupado) return;
    setState(() => _ocupado = true);
    try {
      await widget.api.dejarEnMural(widget.usuario, c, _mensaje.text);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _ocupado = false;
          _error = Social.error(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    final tono = widget.cumple ? const Color(0xFFFF4FA3) : C.acento;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Center(
              child: Container(
                margin: const EdgeInsets.only(top: 10, bottom: 6),
                width: 38,
                height: 4,
                decoration: BoxDecoration(color: C.texto3, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            Text(widget.cumple ? 'Una canción por su cumple 🎂' : 'Dedícale una canción',
                style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900)),
            const SizedBox(height: 4),
            Text('Quedará en el mural de ${widget.nombre}. Lo ven quienes pueden ver su perfil; '
                '${widget.nombre} puede borrarla cuando quiera.', style: estiloSecundario),
            const SizedBox(height: 16),
            Pulsable(
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: _ocupado ? null : _elegir,
                child: Container(
                  padding: const EdgeInsets.all(Esp.m),
                  decoration: BoxDecoration(color: C.superficie, borderRadius: BorderRadius.circular(16), border: Border.all(color: tono.withValues(alpha: 0.4))),
                  child: Row(children: [
                    Portada(url: c?.miniatura ?? '', lado: 56, radio: 10, icono: Icons.music_note_rounded),
                    const SizedBox(width: 12),
                    Expanded(
                      child: c == null
                          ? const Text('Elegir una canción', style: TextStyle(fontWeight: FontWeight.w700, color: C.texto2))
                          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(c.titulo, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800)),
                              Text(c.artista, maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
                            ]),
                    ),
                    Icon(c == null ? Icons.search_rounded : Icons.swap_horiz_rounded, color: C.texto2),
                  ]),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _mensaje,
              maxLength: PaletaPerfil.maxMensajeMural,
              minLines: 1,
              maxLines: 3,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: 'Un mensaje (si quieres)',
                prefixIcon: const Icon(Icons.favorite_border_rounded, size: 20),
                filled: true,
                fillColor: C.superficie2,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
              ),
            ),
            if (_error != null)
              Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_error!, style: const TextStyle(color: C.error, fontWeight: FontWeight.w600))),
            FilledButton.icon(
              onPressed: c == null || _ocupado ? null : _dejar,
              icon: _ocupado
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.black))
                  : const Icon(Icons.push_pin_rounded),
              label: const Text('Dejar en su mural'),
              style: FilledButton.styleFrom(
                  backgroundColor: tono, foregroundColor: Colors.black, minimumSize: const Size.fromHeight(50),
                  shape: const StadiumBorder(), textStyle: const TextStyle(fontWeight: FontWeight.w900)),
            ),
          ]),
        ),
      ),
    );
  }
}

/// La sección «Mural» del perfil. Pide el mural al abrirse y cada vez que cambia [recargar].
class SeccionMural extends StatefulWidget {
  const SeccionMural({
    super.key,
    required this.usuario,
    required this.nombre,
    required this.propio,
    required this.color,
    required this.api,
    this.recargar,
    this.alCambiarAbierto,
  });

  final String usuario;
  final String nombre;
  final bool propio;
  final Color color;
  final PerfilSocialApi? api;
  final Listenable? recargar;

  /// En el mío: abrir o cerrar el mural (lo guarda la página).
  final Future<void> Function(bool abierto)? alCambiarAbierto;

  @override
  State<SeccionMural> createState() => _SeccionMuralState();
}

class _SeccionMuralState extends State<SeccionMural> {
  Mural? _mural;
  bool _cargando = true;

  @override
  void initState() {
    super.initState();
    widget.recargar?.addListener(_cargar);
    _cargar();
  }

  @override
  void dispose() {
    widget.recargar?.removeListener(_cargar);
    super.dispose();
  }

  Future<void> _cargar() async {
    final api = widget.api;
    if (api == null) {
      setState(() => _cargando = false);
      return;
    }
    try {
      final m = await api.mural(widget.usuario);
      if (mounted) {
        setState(() {
          _mural = m;
          _cargando = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _cargando = false);
    }
  }

  Future<void> _dedicar() async {
    final api = widget.api;
    if (api == null) return;
    if (await dedicarEnMural(context, api, usuario: widget.usuario, nombre: widget.nombre, cumple: _mural?.cumpleHoy ?? false)) {
      if (!mounted) return;
      Caudal.leer(context).avisar('Tu canción quedó en el mural de ${widget.nombre}.');
      _cargar();
    }
  }

  Future<void> _borrar(EntradaMural e) async {
    final api = widget.api;
    if (api == null) return;
    final si = await confirmar(context, '¿Quitar esta canción del mural?',
        e.esMia ? 'Se borrará la canción que dejaste.' : 'Se borrará la canción que te dejó ${e.autor.visible}.', si: 'Quitar');
    if (!si) return;
    setState(() => _mural = _mural?.sin(e.id));
    try {
      await api.borrarDeMural(e.id);
    } catch (err) {
      if (mounted) Caudal.leer(context).avisar(Social.error(err));
      _cargar();
    }
  }

  Future<void> _reportar(EntradaMural e) async {
    final api = widget.api;
    if (api == null) return;
    final motivo = await pedirTexto(context, '¿Qué tiene de malo? (opcional)', '');
    if (motivo == null || !mounted) return;
    try {
      await api.reportarMural(e.id, motivo);
      if (mounted) Caudal.leer(context).avisar('Gracias. Lo revisaremos; con varios reportes se oculta solo.');
    } catch (err) {
      if (mounted) Caudal.leer(context).avisar(Social.error(err));
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = _mural;
    if (_cargando || m == null) return const SizedBox.shrink();
    // de alguien que no es mi amigo y sin nada que enseñar, la sección no ocupa lugar
    if (!widget.propio && !m.puedoEscribir && m.entradas.isEmpty) return const SizedBox.shrink();
    final color = widget.color;
    return Padding(
      padding: const EdgeInsets.only(top: Esp.entreSecciones - 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Esp.lado, 0, Esp.s, 6),
          child: Row(children: [
            Text(widget.propio ? 'Mi mural' : 'Su mural', style: estiloTituloSeccion),
            if (m.entradas.isNotEmpty) ...[const SizedBox(width: 8), Text('${m.entradas.length}', style: estiloSecundario)],
            const Spacer(),
            if (widget.propio && widget.alCambiarAbierto != null)
              PopupMenuButton<bool>(
                tooltip: 'Opciones del mural',
                color: C.superficie2,
                onSelected: (abrir) async {
                  await widget.alCambiarAbierto!(abrir);
                  _cargar();
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: !m.abierto,
                    child: ListTile(
                      dense: true,
                      leading: Icon(m.abierto ? Icons.lock_outline_rounded : Icons.lock_open_rounded),
                      title: Text(m.abierto ? 'Cerrar mi mural' : 'Abrir mi mural'),
                    ),
                  ),
                ],
              ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(Esp.lado, 0, Esp.lado, 10),
          child: Text(
            widget.propio
                ? (m.abierto
                    ? 'Tus amigos te dejan aquí canciones dedicadas. Puedes quitar la que quieras.'
                    : 'Tu mural está cerrado: nadie puede dejarte canciones y los demás no lo ven.')
                : 'Canciones que le dedicaron sus amigos.',
            style: estiloSecundario,
          ),
        ),
        if (m.puedoEscribir)
          Padding(
            padding: const EdgeInsets.fromLTRB(Esp.lado, 0, Esp.lado, 10),
            child: OutlinedButton.icon(
              onPressed: _dedicar,
              icon: const Icon(Icons.add_rounded),
              label: Text(m.entradas.isEmpty ? 'Sé la primera persona en dedicarle una canción' : 'Dedicarle una canción',
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              style: OutlinedButton.styleFrom(
                  foregroundColor: Color.lerp(color, Colors.white, 0.35), side: BorderSide(color: color.withValues(alpha: 0.5)),
                  shape: const StadiumBorder(), padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12)),
            ),
          ),
        for (final (i, e) in m.entradas.take(30).indexed)
          Entrada(
            indice: i,
            child: TarjetaMural(
              entrada: e,
              color: color,
              indice: i,
              alReproducir: () => Caudal.leer(context).reproducirPista(context, e.cancion.comoPista()),
              alAbrirAutor: () => abrirPerfil(context, e.autor.usuario),
              alBorrar: e.puedoBorrar ? () => _borrar(e) : null,
              alReportar: !e.esMia && !widget.propio ? () => _reportar(e) : null,
            ),
          ),
      ]),
    );
  }
}

/// Una canción del mural: como un papelito pegado, un poco inclinado, con la carátula, el mensaje y
/// quién la dejó. Las de cumpleaños llevan su globito.
class TarjetaMural extends StatelessWidget {
  const TarjetaMural({
    super.key,
    required this.entrada,
    required this.color,
    this.indice = 0,
    this.alReproducir,
    this.alAbrirAutor,
    this.alBorrar,
    this.alReportar,
  });

  final EntradaMural entrada;
  final Color color;
  final int indice;
  final VoidCallback? alReproducir;
  final VoidCallback? alAbrirAutor;
  final VoidCallback? alBorrar;
  final VoidCallback? alReportar;

  @override
  Widget build(BuildContext context) {
    final e = entrada;
    final giro = ((indice % 3) - 1) * 0.008;
    final tono = e.deCumple ? const Color(0xFFFF4FA3) : color;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Esp.lado, 0, Esp.lado, 12),
      child: Transform.rotate(
        angle: giro,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [tono.withValues(alpha: 0.2), C.superficie],
            ),
            border: Border.all(color: tono.withValues(alpha: 0.3)),
            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.25), blurRadius: 10, offset: const Offset(0, 4))],
          ),
          child: Stack(children: [
            // la chinche que la sostiene
            Positioned(
              top: 6,
              left: 0,
              right: 0,
              child: Center(
                child: Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: tono, boxShadow: [BoxShadow(color: tono.withValues(alpha: 0.6), blurRadius: 6)]),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Esp.m, 18, 4, Esp.m),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Semantics(
                    button: alReproducir != null,
                    label: 'Escuchar ${e.cancion.titulo}',
                    excludeSemantics: true,
                    child: GestureDetector(
                      onTap: alReproducir,
                      child: Stack(alignment: Alignment.center, children: [
                        Portada(url: e.cancion.miniatura, lado: 58, radio: 12),
                        Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.black.withValues(alpha: 0.5)),
                          child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 20),
                        ),
                      ]),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(e.cancion.titulo, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                      Text(e.cancion.artista, maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
                    ]),
                  ),
                  if (e.deCumple)
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Transform.rotate(angle: math.pi / 14, child: const Text('🎈', style: TextStyle(fontSize: 22))),
                    ),
                  if (alBorrar != null || alReportar != null)
                    PopupMenuButton<String>(
                      tooltip: 'Más opciones',
                      color: C.superficie2,
                      onSelected: (v) => v == 'borrar' ? alBorrar?.call() : alReportar?.call(),
                      itemBuilder: (_) => [
                        if (alBorrar != null)
                          const PopupMenuItem(value: 'borrar',
                              child: ListTile(dense: true, leading: Icon(Icons.delete_outline_rounded), title: Text('Quitar del mural'))),
                        if (alReportar != null)
                          const PopupMenuItem(value: 'reportar',
                              child: ListTile(dense: true, leading: Icon(Icons.flag_outlined), title: Text('Reportar'))),
                      ],
                    ),
                ]),
                if (e.mensaje.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text('“${e.mensaje}”', style: const TextStyle(fontSize: 15, fontStyle: FontStyle.italic, height: 1.3)),
                ],
                const SizedBox(height: 10),
                InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: alAbrirAutor,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    AvatarPerfil(nombre: e.autor.visible, fotoUrl: e.autor.fotoUrl, radio: 11, marco: e.autor.marco),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                          '${e.esMia ? 'Tú' : e.autor.visible}${e.deCumple ? ' · por su cumple' : ''} · ${haceCuanto(e.creado)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: estiloDetalle),
                    ),
                  ]),
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
