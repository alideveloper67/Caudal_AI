// Pantallas del «Momento Caudal» (lib/nucleo/momento_caudal.dart, supabase/momento_caudal.sql):
//   * [TarjetaMomentoInicio]: la tarjeta de Inicio mientras el Momento de hoy está activo, con la cuenta
//     atrás de 2:00 (o «vas tarde, aún puedes»), y después «Ver los Momentos de hoy».
//   * [MomentoPagina]: compartir el tuyo (lo que suena o una canción elegida + un texto corto) y el feed
//     «Momentos de hoy» de tus amigos y de quien sigues, bloqueado hasta que compartes el tuyo.
//   * [RachaMomentoPerfil]: la racha de días seguidos, para el perfil.

import 'dart:async';

import 'package:flutter/material.dart';

import '../nucleo/coleccion.dart' show Json;
import '../nucleo/momento_caudal.dart';
import '../nucleo/nube.dart';
import '../nucleo/notificaciones.dart' show Novedades;
import '../nucleo/social.dart' show CancionFav;
import '../nucleo/vida_app.dart' show Sondeo;
import 'comunes.dart';
import 'paginas/perfil_comun.dart';
import 'premium/elegir_cancion.dart';
import 'servicios.dart';
import 'tema.dart';

MomentoApi? _apiDe(BuildContext context) {
  try {
    final sesion = Caudal.leer(context).cuenta.sesion;
    if (sesion == null || sesion.acceso.isEmpty) return null;
    return MomentoApi.de(sesion);
  } catch (_) {
    return null;
  }
}

const _degradado = [Color(0xFFFFB020), Color(0xFFFF5E7E)];

// ============================================================ tarjeta de Inicio

/// La tarjeta de Inicio. No ocupa lugar si el Momento de hoy aún no llegó (o sin sesión).
class TarjetaMomentoInicio extends StatefulWidget {
  const TarjetaMomentoInicio({super.key, this.api, this.alAbrir, this.cadaCuanto = const Duration(minutes: 3)});

  /// La capa de datos (sin ella se toma la de la sesión abierta).
  final MomentoApi? api;

  /// Qué hacer al tocar (sin esto abre [MomentoPagina]).
  final VoidCallback? alAbrir;

  /// Cada cuánto vuelve a preguntar mientras se ve Inicio (además de al llegar el aviso).
  final Duration cadaCuanto;

  @override
  State<TarjetaMomentoInicio> createState() => _TarjetaMomentoInicioState();
}

class _TarjetaMomentoInicioState extends State<TarjetaMomentoInicio> {
  EstadoMomento? _estado;
  // solo con Caudal a la vista e Inicio sin tapar (antes: cada 3 min toda la noche, 20 peticiones por hora
  // con la pantalla apagada); al volver a verse pregunta en el acto
  late final Sondeo _sondeo = Sondeo(widget.cadaCuanto, _cargar);
  Timer? _segundero;
  bool _cargando = false;

  @override
  void initState() {
    super.initState();
    Novedades.pulsoMomento.addListener(_cargar);
    _sondeo.iniciar();
    WidgetsBinding.instance.addPostFrameCallback((_) => _cargar());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sondeo.seguirPantalla(context);
  }

  @override
  void dispose() {
    Novedades.pulsoMomento.removeListener(_cargar);
    _sondeo.detener();
    _segundero?.cancel();
    super.dispose();
  }

  Future<void> _cargar() async {
    if (_cargando || !mounted) return;
    final api = widget.api ?? _apiDe(context);
    if (api == null) return;
    _cargando = true;
    try {
      final e = await api.estado();
      if (!mounted) return;
      setState(() => _estado = e);
      _armarSegundero();
    } catch (_) {
      // sin red: se queda como estaba
    } finally {
      _cargando = false;
    }
  }

  void _armarSegundero() {
    _segundero?.cancel();
    final e = _estado;
    if (e == null || !e.activo || e.publicado || !e.aTiempo()) return;
    _segundero = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() {});
      if (!(_estado?.aTiempo() ?? false)) t.cancel();
    });
  }

  Future<void> _abrir() async {
    if (widget.alAbrir != null) return widget.alAbrir!();
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => MomentoPagina(api: widget.api)));
    unawaited(_cargar());
  }

  @override
  Widget build(BuildContext context) {
    final e = _estado;
    if (e == null || !e.mostrarTarjeta) return const SizedBox.shrink();
    final tema = Theme.of(context).textTheme;
    final aTiempo = e.aTiempo();
    final String titulo, detalle, boton;
    if (e.publicado) {
      titulo = 'Tu Momento de hoy ya está';
      detalle = e.racha > 0 ? '${ReglasMomento.racha(e.racha)} · Mira lo que suena en tu gente' : 'Mira lo que suena en tu gente';
      boton = 'Ver los Momentos de hoy';
    } else if (aTiempo) {
      titulo = '¡Es el Momento Caudal!';
      detalle = 'Comparte lo que suena ahora';
      boton = 'Compartir';
    } else {
      titulo = 'Momento Caudal';
      detalle = 'Vas tarde, pero aún puedes compartir lo que suena';
      boton = 'Compartir tarde';
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(Esp.lado, 8, Esp.lado, 8),
      child: Semantics(
        container: true,
        liveRegion: aTiempo,
        child: Material(
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: Ink(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                  colors: e.publicado ? [C.superficie2, C.superficie3] : _degradado,
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight),
            ),
            child: InkWell(
              key: const ValueKey('momento_tarjeta'),
              onTap: _abrir,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Row(children: [
                  Icon(e.publicado ? Icons.check_circle_rounded : Icons.bolt_rounded,
                      color: e.publicado ? C.exito : Colors.white, size: 30),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(titulo,
                          style: tema.titleMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 2),
                      Text(detalle, style: tema.bodyMedium?.copyWith(color: Colors.white.withValues(alpha: 0.9))),
                      const SizedBox(height: 10),
                      FilledButton(
                        onPressed: _abrir,
                        style: FilledButton.styleFrom(
                            backgroundColor: Colors.white, foregroundColor: const Color(0xFF3A1020)),
                        child: Text(boton),
                      ),
                    ]),
                  ),
                  if (!e.publicado && aTiempo) ...[
                    const SizedBox(width: 10),
                    Text(ReglasMomento.cuentaAtras(e.restante()),
                        key: const ValueKey('momento_cuenta'),
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 34,
                            fontWeight: FontWeight.w900,
                            fontFeatures: [FontFeature.tabularFigures()])),
                  ],
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ============================================================ la página

/// Compartir tu Momento y ver los de hoy.
class MomentoPagina extends StatefulWidget {
  const MomentoPagina({super.key, this.api, this.sonando, this.elegir});

  final MomentoApi? api;

  /// Lo que suena ahora (sin esto se toma del reproductor).
  final Json? sonando;

  /// Elegir otra canción (sin esto, la hoja de siempre).
  final Future<Json?> Function(BuildContext context)? elegir;

  @override
  State<MomentoPagina> createState() => _MomentoPaginaState();
}

class _MomentoPaginaState extends State<MomentoPagina> {
  MomentoApi? _api;
  EstadoMomento? _estado;
  FeedMomentos? _feed;
  bool _cargando = true;
  String? _fallo;
  Timer? _segundero;

  // compartir
  CancionFav? _cancion;
  final _texto = TextEditingController();
  bool _publicando = false;
  String? _falloPublicar;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_api == null) {
      _api = widget.api ?? _apiDe(context);
      _cancion ??= _cancionSonando();
      unawaited(_cargar());
    }
  }

  CancionFav? _cancionSonando() {
    Json? p = widget.sonando;
    if (p == null) {
      try {
        p = Caudal.leer(context).reproductor.actual;
      } catch (_) {}
    }
    return p != null && esCancionEnLinea(p) ? CancionFav.dePista(p) : null;
  }

  @override
  void dispose() {
    _segundero?.cancel();
    _texto.dispose();
    super.dispose();
  }

  Future<void> _cargar() async {
    final api = _api;
    if (api == null) {
      setState(() {
        _cargando = false;
        _fallo = 'Inicia sesión para ver y compartir los Momentos.';
      });
      return;
    }
    try {
      final r = await Future.wait([api.estado(), api.feed()]);
      if (!mounted) return;
      setState(() {
        _estado = r[0] as EstadoMomento?;
        _feed = r[1] as FeedMomentos?;
        _cargando = false;
        _fallo = _estado == null ? 'El Momento Caudal aún no está disponible. Vuelve a probar más tarde.' : null;
      });
      _armarSegundero();
    } on ErrorNube catch (e) {
      if (mounted) {
        setState(() {
          _cargando = false;
          _fallo = e.mensaje;
        });
      }
    }
  }

  void _armarSegundero() {
    _segundero?.cancel();
    final e = _estado;
    if (e == null || e.publicado || !e.aTiempo()) return;
    _segundero = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() {});
      if (!(_estado?.aTiempo() ?? false)) t.cancel();
    });
  }

  Future<void> _elegir() async {
    final p = await (widget.elegir ?? (c) => elegirCancion(c, titulo: 'La canción de tu Momento'))(context);
    if (p != null && mounted) setState(() => _cancion = CancionFav.dePista(p));
  }

  Future<void> _publicar() async {
    final api = _api, c = _cancion;
    if (api == null || c == null || _publicando) return;
    setState(() {
      _publicando = true;
      _falloPublicar = null;
    });
    try {
      final m = await api.publicar(c, texto: _texto.text);
      if (!mounted) return;
      if (m != null) _estado = _estado?.conMio(m);
      _texto.clear();
      _publicando = false;
      await _cargar();
    } on ErrorNube catch (e) {
      if (mounted) {
        setState(() {
          _publicando = false;
          _falloPublicar = e.mensaje;
        });
      }
    }
  }

  Future<void> _meGusta(Momento m) async {
    final api = _api, f = _feed;
    if (api == null || f == null) return;
    final si = !m.meGusta;
    setState(() => _feed = f.cambiar(m.conMeGusta(si)));
    try {
      final nuevo = await api.meGusta(m.id, si);
      if (nuevo != null && mounted) setState(() => _feed = _feed?.cambiar(nuevo));
    } on ErrorNube catch (e) {
      if (!mounted) return;
      setState(() => _feed = _feed?.cambiar(m));
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(e.mensaje)));
    }
  }

  void _escuchar(Momento m) {
    try {
      unawaited(Caudal.leer(context).reproductor.reproducirPista(m.cancion.comoPista()));
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Momentos de hoy')),
      body: _cargando
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _cargar,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(Esp.lado, 8, Esp.lado, 32),
                children: [
                  if (_fallo != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 40),
                      child: Text(_fallo!, textAlign: TextAlign.center, style: estiloSecundario),
                    )
                  else ...[
                    _cabecera(context),
                    const SizedBox(height: 18),
                    ..._lista(context),
                  ],
                ],
              ),
            ),
    );
  }

  Widget _cabecera(BuildContext context) {
    final e = _estado!;
    final tema = Theme.of(context).textTheme;
    if (!e.activo) {
      return _Aviso(
        icono: Icons.schedule_rounded,
        titulo: 'El Momento de hoy todavía no llega',
        texto: 'Llega una vez al día, a una hora sorpresa. Te avisaremos para que compartas lo que suena.'
            '${e.racha > 0 ? '\n${ReglasMomento.racha(e.racha)}' : ''}',
      );
    }
    final mio = e.mio;
    if (mio != null) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text('Tu Momento', style: tema.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          const Spacer(),
          if (e.racha > 0) Text(ReglasMomento.racha(e.racha), style: estiloSecundario),
        ]),
        const SizedBox(height: 8),
        TarjetaMomento(momento: mio, alEscuchar: () => _escuchar(mio)),
      ]);
    }
    final aTiempo = e.aTiempo();
    return Container(
      key: const ValueKey('momento_compartir'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: const LinearGradient(colors: _degradado, begin: Alignment.topLeft, end: Alignment.bottomRight),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text(aTiempo ? '¡Es el Momento Caudal!' : 'Comparte tu Momento',
                style: tema.titleLarge?.copyWith(color: Colors.white, fontWeight: FontWeight.w900)),
          ),
          if (aTiempo)
            Text(ReglasMomento.cuentaAtras(e.restante()),
                style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w900,
                    fontFeatures: [FontFeature.tabularFigures()])),
        ]),
        Text(aTiempo ? 'Comparte lo que suena ahora, antes de que llegue a cero.'
            : 'Ya pasaron los 2 minutos: el tuyo saldrá marcado «tarde».',
            style: tema.bodyMedium?.copyWith(color: Colors.white.withValues(alpha: 0.92))),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.22), borderRadius: BorderRadius.circular(14)),
          child: Row(children: [
            Portada(url: _cancion?.miniatura ?? '', lado: 48, radio: 8),
            const SizedBox(width: 10),
            Expanded(
              child: _cancion == null
                  ? Text('No suena nada ahora. Elige una canción.',
                      style: tema.bodyMedium?.copyWith(color: Colors.white))
                  : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(_cancion!.titulo, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: tema.titleSmall?.copyWith(color: Colors.white, fontWeight: FontWeight.w700)),
                      Text(_cancion!.artista, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: tema.bodySmall?.copyWith(color: Colors.white.withValues(alpha: 0.85))),
                    ]),
            ),
            TextButton(
              onPressed: _publicando ? null : _elegir,
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              child: Text(_cancion == null ? 'Elegir' : 'Otra'),
            ),
          ]),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _texto,
          maxLength: ReglasMomento.maxTexto,
          enabled: !_publicando,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            hintText: 'Un texto corto (si quieres)',
            hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.7)),
            counterStyle: TextStyle(color: Colors.white.withValues(alpha: 0.7)),
            filled: true,
            fillColor: Colors.black.withValues(alpha: 0.18),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
          ),
        ),
        if (_falloPublicar != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(_falloPublicar!,
                style: tema.bodyMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.w700)),
          ),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            key: const ValueKey('momento_publicar'),
            onPressed: _cancion == null || _publicando ? null : _publicar,
            style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: const Color(0xFF3A1020)),
            child: Text(_publicando ? 'Compartiendo…' : 'Compartir mi Momento'),
          ),
        ),
      ]),
    );
  }

  List<Widget> _lista(BuildContext context) {
    final f = _feed;
    final tema = Theme.of(context).textTheme;
    if (f == null) return const [];
    if (f.bloqueado) {
      if (f.cuantos == 0) {
        return [const _Aviso(icono: Icons.group_rounded, titulo: 'Aún nadie de tu gente compartió',
            texto: 'Aquí verás los Momentos de tus amigos y de quien sigues.')];
      }
      return [
        _Aviso(
          icono: Icons.lock_rounded,
          titulo: f.cuantos == 1 ? '1 Momento te espera' : '${f.cuantos} Momentos te esperan',
          texto: 'Comparte el tuyo para ver lo que suena en tu gente.',
          personas: f.quienes,
        ),
      ];
    }
    if (f.momentos.isEmpty) {
      return [const _Aviso(icono: Icons.group_rounded, titulo: 'Aún nadie de tu gente compartió hoy',
          texto: 'Cuando tus amigos o quien sigues compartan su Momento, aparecerá aquí.')];
    }
    return [
      Text('De tu gente', style: tema.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
      const SizedBox(height: 8),
      for (final m in f.momentos)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: TarjetaMomento(momento: m, alMeGusta: () => _meGusta(m), alEscuchar: () => _escuchar(m)),
        ),
    ];
  }
}

class _Aviso extends StatelessWidget {
  const _Aviso({required this.icono, required this.titulo, required this.texto, this.personas = const []});
  final IconData icono;
  final String titulo;
  final String texto;
  final List<PersonaMomento> personas;

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: C.superficie2, borderRadius: BorderRadius.circular(18), border: Border.all(color: C.borde)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(icono, color: C.texto2),
          const SizedBox(width: 10),
          Expanded(child: Text(titulo, style: tema.titleSmall?.copyWith(fontWeight: FontWeight.w800))),
        ]),
        const SizedBox(height: 6),
        Text(texto, style: estiloSecundario),
        if (personas.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final p in personas)
              Tooltip(
                message: p.nombre,
                child: Opacity(opacity: 0.55, child: AvatarPerfil(nombre: p.nombre, fotoUrl: p.fotoUrl, radio: 18)),
              ),
          ]),
        ],
      ]),
    );
  }
}

/// Un Momento: quién, la canción, el texto, «tarde» y el me gusta.
class TarjetaMomento extends StatelessWidget {
  const TarjetaMomento({super.key, required this.momento, this.alMeGusta, this.alEscuchar});
  final Momento momento;
  final VoidCallback? alMeGusta;
  final VoidCallback? alEscuchar;

  @override
  Widget build(BuildContext context) {
    final m = momento;
    final tema = Theme.of(context).textTheme;
    final hora = m.creado == null ? '' : '${m.creado!.hour.toString().padLeft(2, '0')}:${m.creado!.minute.toString().padLeft(2, '0')}';
    return Container(
      key: ValueKey('momento_${m.id}'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: C.superficie2, borderRadius: BorderRadius.circular(18), border: Border.all(color: C.borde)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          AvatarPerfil(nombre: m.persona.nombre, fotoUrl: m.persona.fotoUrl, radio: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(m.esMio ? 'Tú' : m.persona.nombre,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: tema.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
              Text([hora, if (m.racha > 1) ReglasMomento.racha(m.racha)].where((x) => x.isNotEmpty).join(' · '),
                  style: estiloSecundario),
            ]),
          ),
          if (m.tarde)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(color: C.superficie3, borderRadius: BorderRadius.circular(10)),
              child: Text(ReglasMomento.tarde(m.retrasoS), style: tema.labelSmall?.copyWith(color: C.texto2)),
            ),
        ]),
        const SizedBox(height: 10),
        InkWell(
          onTap: alEscuchar,
          borderRadius: BorderRadius.circular(12),
          child: Row(children: [
            Portada(url: m.cancion.miniatura, lado: 56, radio: 10),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(m.cancion.titulo, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: tema.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                Text(m.cancion.artista, maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
              ]),
            ),
            if (alEscuchar != null) Icon(Icons.play_circle_fill_rounded, color: C.acento, size: 32),
          ]),
        ),
        if (m.texto.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(m.texto, style: tema.bodyMedium),
        ],
        Row(children: [
          if (!m.esMio)
            IconButton(
              tooltip: m.meGusta ? 'Quitar me gusta' : 'Me gusta',
              onPressed: alMeGusta,
              icon: Icon(m.meGusta ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                  color: m.meGusta ? const Color(0xFFFF5E7E) : C.texto2),
            )
          else
            const Padding(padding: EdgeInsets.all(12), child: Icon(Icons.favorite_rounded, color: Color(0xFFFF5E7E), size: 20)),
          Text(m.totalLikes == 1 ? '1 me gusta' : '${m.totalLikes} me gusta', style: estiloSecundario),
          if (m.esMio && m.personas.isNotEmpty)
            Expanded(
              child: Text(' · ${m.personas.map((p) => p.nombre).take(3).join(', ')}',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
            ),
        ]),
      ]),
    );
  }
}

// ============================================================ perfil

/// «🔥 5 días seguidos de Momento Caudal». No ocupa lugar si no hay racha (o el servidor no la tiene).
class RachaMomentoPerfil extends StatefulWidget {
  const RachaMomentoPerfil({super.key, required this.usuario, this.api});
  final String usuario;
  final MomentoApi? api;

  @override
  State<RachaMomentoPerfil> createState() => _RachaMomentoPerfilState();
}

class _RachaMomentoPerfilState extends State<RachaMomentoPerfil> {
  RachaMomento? _r;
  String _de = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _leer();
  }

  @override
  void didUpdateWidget(RachaMomentoPerfil viejo) {
    super.didUpdateWidget(viejo);
    if (viejo.usuario != widget.usuario) _leer();
  }

  Future<void> _leer() async {
    final u = widget.usuario;
    if (u.isEmpty || u == _de) return;
    _de = u;
    final api = widget.api ?? _apiDe(context);
    if (api == null) return;
    final r = await api.rachaDe(u);
    if (mounted && u == widget.usuario) setState(() => _r = r);
  }

  @override
  Widget build(BuildContext context) {
    final r = _r;
    if (r == null || (r.racha == 0 && r.mejor < 2)) return const SizedBox.shrink();
    final texto = r.racha > 0
        ? '${ReglasMomento.racha(r.racha)} de Momento Caudal'
        : 'Mejor racha de Momento Caudal: ${r.mejor} días';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Container(
        key: const ValueKey('momento_racha'),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(color: C.superficie2, borderRadius: BorderRadius.circular(14), border: Border.all(color: C.borde)),
        child: Text(
          r.racha > 0 && r.mejor > r.racha ? '$texto · mejor: ${r.mejor}' : texto,
          style: estiloSecundario.copyWith(color: C.texto),
        ),
      ),
    );
  }
}
