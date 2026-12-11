import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../../nucleo/emisora.dart';
import '../../nucleo/juntos.dart';
import '../../nucleo/nube.dart';
import '../../nucleo/vida_app.dart' show Sondeo;
import '../comunes.dart';
import '../emojis.dart';
import '../servicios.dart';
import '../tema.dart';
import 'juntos_pagina.dart' show ControlReproductor;
import 'perfil_comun.dart' show AvatarPerfil, abrirPerfil;

/// «Emisora en vivo»: la lista «En vivo ahora», ponerse en vivo, la emisora abierta (locutor u oyente)
/// y el anillo «EN VIVO» del avatar. La lógica está en `nucleo/emisora.dart`.
///
/// Para abrir una emisora por su id (p. ej. desde el aviso caudal://aviso?ir=emisora&id=…):
/// `Navigator.push(MaterialPageRoute(builder: (_) => EmisoraPagina(id: id)))` o [EmisoraPagina.abrir].

/// El rojo de «al aire» (como la luz de un estudio de radio). Solo para lo que está en vivo.
const rojoAire = Color(0xFFFF3D5A);

Servicios? _servicios(BuildContext context) =>
    (context.getElementForInheritedWidgetOfExactType<Caudal>()?.widget as Caudal?)?.s;

/// El servidor de emisoras de la cuenta (nulo sin sesión: se entró sin internet).
ServidorEmisoras? servidorEmisorasDe(BuildContext context) {
  final s = _servicios(context)?.cuenta.sesion;
  return s == null || s.acceso.isEmpty ? null : EmisorasApi(s);
}

void _avisar(BuildContext context, String texto) {
  final s = _servicios(context);
  if (s != null) {
    s.avisar(texto);
  } else {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(texto)));
  }
}

/// Antes de abrir una emisora: deja la sala de «Escuchar juntos» o la otra emisora (si las hay).
Future<bool> _dejarLoDemas(BuildContext context, String id) async {
  final otra = EmisoraEnVivo.activa.value;
  if (otra != null && otra.id != id) {
    final que = otra.soyLocutor ? 'Terminar tu emisora' : 'Salir de la emisora';
    final texto = otra.soyLocutor
        ? 'Estás en vivo con «${otra.titulo}». Para entrar aquí, tu emisora terminará.'
        : 'Estás escuchando «${otra.titulo}». Saldrás de ella.';
    if (!await confirmar(context, que, texto, si: 'Continuar')) return false;
    await otra.terminar();
  }
  final sala = SalaJuntos.activa.value;
  if (sala != null) {
    if (!context.mounted) return false;
    if (!await confirmar(context, 'Salir de la sala', 'Estás en una sala de «Escuchar juntos». Saldrás de ella.',
        si: 'Continuar')) {
      return false;
    }
    await sala.salir();
  }
  return true;
}

String _hace(DateTime? d) {
  if (d == null) return '';
  final m = DateTime.now().difference(d).inMinutes;
  if (m < 1) return 'Empezó ahora';
  if (m < 60) return 'Hace $m min';
  return 'Hace ${m ~/ 60} h ${m % 60} min';
}

String _oyentesTexto(int n) => n == 1 ? '1 oyente' : '$n oyentes';

// ==================================================================== piezas

/// La luz «EN VIVO»: una pastilla roja con un punto que late.
class PastillaEnVivo extends StatefulWidget {
  const PastillaEnVivo({super.key, this.pequena = false});
  final bool pequena;

  @override
  State<PastillaEnVivo> createState() => _PastillaEnVivoState();
}

class _PastillaEnVivoState extends State<PastillaEnVivo> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  @override
  void initState() {
    super.initState();
    _c.repeat(reverse: true);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final quieto = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (quieto) _c.stop();
    final p = widget.pequena;
    return Semantics(
      label: 'En vivo',
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: p ? 6 : 9, vertical: p ? 2 : 4),
        decoration: BoxDecoration(color: rojoAire, borderRadius: BorderRadius.circular(6)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          FadeTransition(
            opacity: quieto ? const AlwaysStoppedAnimation(1) : Tween(begin: 0.35, end: 1.0).animate(_c),
            child: Container(width: p ? 5 : 7, height: p ? 5 : 7,
                decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle)),
          ),
          SizedBox(width: p ? 4 : 6),
          ExcludeSemantics(
            child: Text('EN VIVO',
                style: TextStyle(color: Colors.white, fontSize: p ? 9 : 11, fontWeight: FontWeight.w900, letterSpacing: 1.1)),
          ),
        ]),
      ),
    );
  }
}

/// Ondas de radio que salen de la carátula mientras suena.
class _Ondas extends StatefulWidget {
  const _Ondas({required this.activo, required this.child, required this.lado});
  final bool activo;
  final Widget child;
  final double lado;

  @override
  State<_Ondas> createState() => _OndasState();
}

class _OndasState extends State<_Ondas> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2800));

  @override
  void initState() {
    super.initState();
    if (widget.activo) _c.repeat();
  }

  @override
  void didUpdateWidget(_Ondas old) {
    super.didUpdateWidget(old);
    if (widget.activo && !_c.isAnimating) _c.repeat();
    if (!widget.activo && _c.isAnimating) _c.stop();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final quieto = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final total = widget.lado * 1.5;
    return SizedBox(
      width: total,
      height: total,
      child: Stack(alignment: Alignment.center, children: [
        if (!quieto)
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _c,
                builder: (_, _) => CustomPaint(painter: _PintorOndas(_c.value, widget.lado, widget.activo)),
              ),
            ),
          ),
        widget.child,
      ]),
    );
  }
}

class _PintorOndas extends CustomPainter {
  _PintorOndas(this.t, this.lado, this.activo);
  final double t;
  final double lado;
  final bool activo;

  @override
  void paint(Canvas canvas, Size size) {
    if (!activo) return;
    final centro = size.center(Offset.zero);
    final base = lado / 2;
    final extra = size.width / 2 - base;
    for (var i = 0; i < 3; i++) {
      final f = (t + i / 3) % 1;
      final r = base + extra * f;
      final p = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2 * (1 - f) + 0.6
        ..color = rojoAire.withValues(alpha: (1 - f) * 0.55);
      canvas.drawCircle(centro, r, p);
    }
  }

  @override
  bool shouldRepaint(_PintorOndas o) => o.t != t || o.activo != activo;
}

// ==================================================================== lista «En vivo ahora»

/// Las emisoras en el aire que puedes oír: primero las de gente que sigues y tus amigos.
class EmisorasPagina extends StatefulWidget {
  const EmisorasPagina({super.key, this.servidor});

  /// Para pruebas: si no se da, el de la cuenta.
  final ServidorEmisoras? servidor;

  @override
  State<EmisorasPagina> createState() => _EmisorasPaginaState();
}

class _EmisorasPaginaState extends State<EmisorasPagina> {
  ServidorEmisoras? _srv;
  List<EmisoraResumen>? _lista;
  String? _error;
  // cada 20 s solo con la lista a la vista (antes seguía con la app en segundo plano o tapada por la
  // emisora abierta: 180 peticiones por hora); al volver a verse se pone al día en el acto
  late final Sondeo _refresco = Sondeo(const Duration(seconds: 20), () => _cargar(silencioso: true));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_srv == null) {
      _srv = widget.servidor ?? servidorEmisorasDe(context);
      _cargar();
      _refresco.iniciar();
    }
    _refresco.seguirPantalla(context);
  }

  @override
  void dispose() {
    _refresco.detener();
    super.dispose();
  }

  Future<void> _cargar({bool silencioso = false}) async {
    final s = _srv;
    if (s == null) {
      setState(() => _error = 'Entra con tu cuenta y conéctate a internet para ver quién está en vivo.');
      return;
    }
    if (!silencioso) setState(() => _error = null);
    try {
      final l = await s.enVivo();
      if (mounted) setState(() => _lista = l);
    } catch (e) {
      if (mounted && !silencioso) {
        setState(() => _error = e is ErrorNube ? e.mensaje : 'No se pudo cargar. Revisa tu conexión a internet.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = _lista;
    final cercanas = l?.where((e) => e.cercana || e.esMia).toList() ?? const [];
    final otras = l?.where((e) => !e.cercana && !e.esMia).toList() ?? const [];
    return Scaffold(
      backgroundColor: C.fondo,
      appBar: AppBar(title: const Text('En vivo'), backgroundColor: C.fondo),
      floatingActionButton: _srv == null
          ? null
          : ValueListenableBuilder<EmisoraEnVivo?>(
              valueListenable: EmisoraEnVivo.activa,
              builder: (_, activa, _) => activa != null && activa.soyLocutor
                  ? FloatingActionButton.extended(
                      heroTag: 'emisora_fab',
                      backgroundColor: rojoAire,
                      foregroundColor: Colors.white,
                      onPressed: () => EmisoraPagina.abrir(context, activa.id, servidor: _srv),
                      icon: const Icon(Icons.podcasts_rounded),
                      label: const Text('Volver a mi emisora'),
                    )
                  : FloatingActionButton.extended(
                      heroTag: 'emisora_fab',
                      backgroundColor: rojoAire,
                      foregroundColor: Colors.white,
                      onPressed: () => ponerseEnVivo(context, servidor: _srv).then((_) => _cargar(silencioso: true)),
                      icon: const Icon(Icons.sensors_rounded),
                      label: const Text('Ponerme en vivo'),
                    ),
            ),
      body: RefreshIndicator(
        onRefresh: _cargar,
        child: _error != null
            ? ListView(children: [
                const SizedBox(height: 80),
                Vacio(icono: Icons.wifi_off_rounded, titulo: 'No se pudo cargar', texto: _error!, error: true,
                    alAccion: _srv == null ? null : _cargar),
              ])
            : l == null
                ? const Center(child: CircularProgressIndicator())
                : l.isEmpty
                    ? ListView(children: const [
                        SizedBox(height: 80),
                        Vacio(
                          icono: Icons.sensors_rounded,
                          titulo: 'Nadie está en vivo ahora',
                          texto: 'Ponte en vivo y lo que suene en tu Caudal lo oirán tus amigos a la vez que tú.',
                        ),
                      ])
                    : ListView(padding: const EdgeInsets.fromLTRB(Esp.lado, 4, Esp.lado, 110), children: [
                        if (cercanas.isNotEmpty) ...[
                          const _Encabezado('De gente que sigues'),
                          for (final e in cercanas) _FilaEmisora(e: e, alTocar: () => _abrir(e)),
                        ],
                        if (otras.isNotEmpty) ...[
                          _Encabezado(cercanas.isEmpty ? 'En vivo ahora' : 'Más emisoras'),
                          for (final e in otras) _FilaEmisora(e: e, alTocar: () => _abrir(e)),
                        ],
                      ]),
      ),
    );
  }

  Future<void> _abrir(EmisoraResumen e) async {
    await EmisoraPagina.abrir(context, e.id, servidor: _srv);
    if (mounted) _cargar(silencioso: true);
  }
}

class _Encabezado extends StatelessWidget {
  const _Encabezado(this.texto);
  final String texto;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(2, 18, 2, 8),
        child: Text(texto.toUpperCase(),
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.2, color: C.texto3)),
      );
}

class _FilaEmisora extends StatelessWidget {
  const _FilaEmisora({required this.e, required this.alTocar});
  final EmisoraResumen e;
  final VoidCallback alTocar;

  @override
  Widget build(BuildContext context) {
    final suena = e.pista != null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Material(
        color: C.superficie,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: alTocar,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              Stack(clipBehavior: Clip.none, children: [
                Container(
                  padding: const EdgeInsets.all(2.5),
                  decoration: const BoxDecoration(shape: BoxShape.circle, color: rojoAire),
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(shape: BoxShape.circle, color: C.superficie),
                    child: AvatarPerfil(nombre: e.visible, fotoUrl: e.fotoUrl, radio: 26),
                  ),
                ),
                const Positioned(bottom: -6, left: -24, right: -24, child: Center(child: PastillaEnVivo(pequena: true))),
              ]),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(e.titulo, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 2),
                  Text(e.esMia ? 'Tu emisora' : e.visible, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, color: C.texto2)),
                  const SizedBox(height: 6),
                  Row(children: [
                    Icon(suena ? Icons.graphic_eq_rounded : Icons.volume_off_rounded, size: 14,
                        color: suena ? rojoAire : C.texto3),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        suena
                            ? '${e.tituloPista}${e.artistaPista.isEmpty ? '' : ' · ${e.artistaPista}'}'
                            : 'Aún no suena nada',
                        maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12.5, color: C.texto2),
                      ),
                    ),
                  ]),
                ]),
              ),
              const SizedBox(width: 10),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                if (suena) Portada(url: e.miniatura, lado: 44, radio: 8),
                const SizedBox(height: 6),
                Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.headphones_rounded, size: 13, color: C.texto3),
                  const SizedBox(width: 3),
                  Text('${e.oyentes}', style: const TextStyle(fontSize: 12, color: C.texto2,
                      fontFeatures: [FontFeature.tabularFigures()])),
                ]),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}

// ==================================================================== ponerse en vivo

/// Hoja para ponerse en vivo: título y quién puede oírla. Abre la emisora si sale bien.
Future<void> ponerseEnVivo(BuildContext context, {ServidorEmisoras? servidor}) async {
  final srv = servidor ?? servidorEmisorasDe(context);
  final s = _servicios(context);
  if (srv == null || s == null) {
    _avisar(context, 'Entra con tu cuenta y conéctate a internet para ponerte en vivo.');
    return;
  }
  final r = await showModalBottomSheet<(String, AlcanceEmisora)>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: C.panel,
    builder: (_) => _HojaEnVivo(nombre: s.cuenta.nombre),
  );
  if (r == null || !context.mounted) return;
  if (!await _dejarLoDemas(context, '')) return;
  if (!context.mounted) return;
  try {
    final e = await EmisoraEnVivo.empezar(servidor: srv, control: ControlReproductor(s.reproductor, titulo: r.$1),
        titulo: r.$1, alcance: r.$2);
    EmisoraEnVivo.activa.value = e;
    if (!context.mounted) return;
    await EmisoraPagina.abrir(context, e.id, servidor: srv);
  } on ErrorJuntos catch (e) {
    if (context.mounted) _avisar(context, e.mensaje);
  } on ErrorNube catch (e) {
    if (context.mounted) _avisar(context, e.mensaje);
  } catch (_) {
    if (context.mounted) _avisar(context, 'No se pudo empezar la emisora. Revisa tu conexión a internet.');
  }
}

class _HojaEnVivo extends StatefulWidget {
  const _HojaEnVivo({required this.nombre, this.titulo = '', this.alcance = AlcanceEmisora.amigos,
      this.cambiar = false});
  final String nombre;
  final String titulo;
  final AlcanceEmisora alcance;
  final bool cambiar;

  @override
  State<_HojaEnVivo> createState() => _HojaEnVivoState();
}

class _HojaEnVivoState extends State<_HojaEnVivo> {
  late final _campo = TextEditingController(
      text: widget.titulo.isNotEmpty ? widget.titulo : (widget.nombre.trim().isEmpty ? '' : 'La emisora de ${widget.nombre.trim()}'));
  late AlcanceEmisora _alcance = widget.alcance;

  @override
  void dispose() {
    _campo.dispose();
    super.dispose();
  }

  void _listo() => Navigator.of(context).pop((_campo.text.trim().isEmpty ? 'Mi emisora' : _campo.text.trim(), _alcance));

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          if (!widget.cambiar) ...[const PastillaEnVivo(), const SizedBox(width: 10)],
          Text(widget.cambiar ? 'Ajustes de la emisora' : 'Ponerte en vivo', style: estiloTituloSeccion),
        ]),
        const SizedBox(height: 6),
        if (!widget.cambiar)
          const Text('Lo que suene en tu Caudal lo oirán a la vez quienes entren. Solo tú eliges la música.',
              style: estiloSecundario),
        const SizedBox(height: 18),
        TextField(
          controller: _campo,
          maxLength: 60,
          textCapitalization: TextCapitalization.sentences,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _listo(),
          decoration: const InputDecoration(labelText: 'Título de la emisora', border: OutlineInputBorder()),
        ),
        const SizedBox(height: 8),
        const Text('Quién puede oírla', style: TextStyle(fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        RadioGroup<AlcanceEmisora>(
          groupValue: _alcance,
          onChanged: (v) => setState(() => _alcance = v ?? _alcance),
          child: Column(children: [
            for (final a in AlcanceEmisora.values)
              RadioListTile<AlcanceEmisora>(
                value: a,
                contentPadding: EdgeInsets.zero,
                activeColor: rojoAire,
                title: Text(a.etiqueta, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(a.detalle, style: estiloSubTarjeta),
              ),
          ]),
        ),
        const Text('Si eres menor de edad, tu emisora la oyen solo tus amigos.', style: estiloDetalle),
        const SizedBox(height: 16),
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: rojoAire, foregroundColor: Colors.white,
              minimumSize: const Size.fromHeight(50)),
          onPressed: _listo,
          icon: Icon(widget.cambiar ? Icons.check_rounded : Icons.sensors_rounded),
          label: Text(widget.cambiar ? 'Guardar' : 'Empezar emisora'),
        ),
      ]),
    );
  }
}

// ==================================================================== la emisora abierta

/// Una emisora abierta por su id. Si ya es la activa (la mía o la que escucho) la enseña; si no,
/// entra a escucharla.
class EmisoraPagina extends StatefulWidget {
  const EmisoraPagina({super.key, required this.id, this.servidor});
  final String id;

  /// Para pruebas: si no se da, el de la cuenta.
  final ServidorEmisoras? servidor;

  static Future<void> abrir(BuildContext context, String id, {ServidorEmisoras? servidor}) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => EmisoraPagina(id: id, servidor: servidor)));

  @override
  State<EmisoraPagina> createState() => _EmisoraPaginaState();
}

class _EmisoraPaginaState extends State<EmisoraPagina> {
  EmisoraEnVivo? _emisora;
  String? _error;
  bool _empezado = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_empezado) return;
    _empezado = true;
    final activa = EmisoraEnVivo.activa.value;
    if (activa != null && activa.id == widget.id && !activa.cerrada) {
      _emisora = activa;
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => _entrar());
    }
  }

  Future<void> _entrar() async {
    final srv = widget.servidor ?? servidorEmisorasDe(context);
    final s = _servicios(context);
    if (srv == null || s == null) {
      setState(() => _error = 'Entra con tu cuenta y conéctate a internet para escuchar emisoras.');
      return;
    }
    if (!await _dejarLoDemas(context, widget.id)) {
      if (mounted) Navigator.of(context).maybePop();
      return;
    }
    if (!mounted) return;
    setState(() => _error = null);
    try {
      final e = await EmisoraEnVivo.sintonizar(widget.id, servidor: srv,
          control: ControlReproductor(s.reproductor, titulo: 'Emisora en vivo'));
      EmisoraEnVivo.activa.value = e;
      if (mounted) setState(() => _emisora = e);
    } on ErrorJuntos catch (e) {
      if (mounted) setState(() => _error = e.mensaje);
    } on ErrorNube catch (e) {
      if (mounted) setState(() => _error = e.mensaje);
    } catch (_) {
      if (mounted) setState(() => _error = 'No se pudo abrir la emisora. Revisa tu conexión a internet.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final e = _emisora;
    if (e != null) return VistaEmisora(emisora: e);
    return Scaffold(
      backgroundColor: C.fondo,
      appBar: AppBar(backgroundColor: C.fondo, title: const Text('Emisora')),
      body: _error == null
          ? const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
              CircularProgressIndicator(color: rojoAire),
              SizedBox(height: 14),
              Text('Sintonizando…', style: estiloSecundario),
            ]))
          : Center(
              child: Vacio(icono: Icons.sensors_off_rounded, titulo: 'No se pudo entrar', texto: _error!,
                  alAccion: _entrar, textoAccion: 'Reintentar'),
            ),
    );
  }
}

class _Flotante {
  _Flotante(this.emoji, this.x, this.nombre);
  final String emoji;
  final double x;
  final String nombre;
  final key = UniqueKey();
}

/// La emisora en el aire: carátula con ondas, lo que suena, oyentes, chat y reacciones.
/// El locutor ve además quién escucha, los ajustes y «Terminar».
class VistaEmisora extends StatefulWidget {
  const VistaEmisora({super.key, required this.emisora});
  final EmisoraEnVivo emisora;

  @override
  State<VistaEmisora> createState() => _VistaEmisoraState();
}

class _VistaEmisoraState extends State<VistaEmisora> {
  final _campo = TextEditingController();
  final _flotantes = <_Flotante>[];
  final _azar = Random();
  StreamSubscription<ReaccionEmisora>? _sub;

  EmisoraEnVivo get e => widget.emisora;

  @override
  void initState() {
    super.initState();
    _sub = e.reacciones.listen((r) {
      if (!mounted || _flotantes.length > 30) return;
      setState(() => _flotantes.add(_Flotante(r.emoji, 0.55 + _azar.nextDouble() * 0.4, r.deMi ? '' : r.nombre)));
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _campo.dispose();
    super.dispose();
  }

  void _enviar() {
    final no = e.enviarChat(_campo.text);
    if (no != null) {
      _avisar(context, no);
    } else {
      _campo.clear();
    }
  }

  Future<void> _terminar() async {
    if (e.soyLocutor) {
      if (!await confirmar(context, 'Terminar emisora', 'Quienes te escuchan dejarán de oírte.', si: 'Terminar')) return;
      await e.terminar();
    } else {
      await e.salir();
      if (mounted) Navigator.of(context).maybePop();
    }
  }

  Future<void> _ajustes() async {
    final r = await showModalBottomSheet<(String, AlcanceEmisora)>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: C.panel,
      builder: (_) => _HojaEnVivo(nombre: '', titulo: e.titulo, alcance: e.alcance, cambiar: true),
    );
    if (r == null) return;
    final no = await e.ajustar(nuevoTitulo: r.$1, nuevoAlcance: r.$2);
    if (no != null && mounted) _avisar(context, no);
  }

  void _verOyentes() => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        backgroundColor: C.panel,
        builder: (_) => _HojaOyentes(emisora: e),
      );

  Future<void> _cerrarModeracion() async {
    final srv = e.servidor;
    if (!await confirmar(context, 'Cerrar emisora', 'La emisora terminará para todos. Úsalo solo si incumple las normas.',
        si: 'Cerrar emisora')) {
      return;
    }
    try {
      final r = await srv.cerrarModeracion(e.id, 'Cerrada por moderación');
      if (mounted) _avisar(context, r == 'cerrada' ? 'Emisora cerrada.' : 'Esta emisora ya no estaba en el aire.');
      await e.salir();
      if (mounted) Navigator.of(context).maybePop();
    } catch (_) {
      if (mounted) _avisar(context, 'No se pudo cerrar. Revisa tu conexión.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: e,
      builder: (context, _) {
        final aviso = e.aviso;
        if (aviso != null) {
          e.aviso = null;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _avisar(context, aviso);
          });
        }
        if (e.cerrada) return _Terminada(emisora: e);
        final teclado = MediaQuery.viewInsetsOf(context).bottom > 0;
        return Scaffold(
          backgroundColor: C.fondo,
          appBar: AppBar(
            backgroundColor: C.fondo,
            titleSpacing: 0,
            title: Row(children: [
              const PastillaEnVivo(),
              const SizedBox(width: 10),
              Expanded(child: Text(e.titulo, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
            ]),
            actions: [
              Semantics(
                label: '${_oyentesTexto(e.oyentesAhora)} ahora',
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(children: [
                    const Icon(Icons.headphones_rounded, size: 18, color: C.texto2),
                    const SizedBox(width: 4),
                    ExcludeSemantics(
                      child: Text('${e.oyentesAhora}', style: const TextStyle(fontWeight: FontWeight.w800,
                          fontFeatures: [FontFeature.tabularFigures()])),
                    ),
                  ]),
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'Más opciones',
                onSelected: (v) {
                  switch (v) {
                    case 'ajustes':
                      _ajustes();
                    case 'oyentes':
                      _verOyentes();
                    case 'perfil':
                      abrirPerfil(context, e.datos.usuario);
                    case 'moderar':
                      _cerrarModeracion();
                    case 'fin':
                      _terminar();
                  }
                },
                itemBuilder: (_) => [
                  if (e.soyLocutor) const PopupMenuItem(value: 'oyentes', child: Text('Quién escucha')),
                  if (e.soyLocutor) const PopupMenuItem(value: 'ajustes', child: Text('Título y quién puede oírla')),
                  if (!e.soyLocutor && e.datos.usuario.isNotEmpty)
                    const PopupMenuItem(value: 'perfil', child: Text('Ver perfil del locutor')),
                  if (e.entrada.puedoCerrar)
                    const PopupMenuItem(value: 'moderar', child: Text('Cerrar por moderación')),
                  PopupMenuItem(value: 'fin', child: Text(e.soyLocutor ? 'Terminar emisora' : 'Salir de la emisora')),
                ],
              ),
            ],
          ),
          body: Stack(children: [
            Column(children: [
              AnimatedSize(
                duration: Mov.normal,
                curve: Mov.curva,
                child: teclado ? _cabeceraCompacta() : _escenario(),
              ),
              _estado(),
              Expanded(child: _ChatEmisora(emisora: e)),
              _barra(),
            ]),
            Positioned.fill(
              child: IgnorePointer(
                child: LayoutBuilder(
                  builder: (_, c) => Stack(children: [
                    for (final f in _flotantes)
                      _EmojiSube(
                        key: f.key,
                        flotante: f,
                        ancho: c.maxWidth,
                        alto: c.maxHeight,
                        alTerminar: () {
                          if (mounted) setState(() => _flotantes.remove(f));
                        },
                      ),
                  ]),
                ),
              ),
            ),
          ]),
        );
      },
    );
  }

  Widget _escenario() {
    final p = e.pista;
    final d = e.datos;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Esp.lado, 4, Esp.lado, 8),
      child: Column(children: [
        _Ondas(
          activo: e.suena && !e.senalPerdida,
          lado: 168,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              boxShadow: [BoxShadow(color: rojoAire.withValues(alpha: 0.25), blurRadius: 30, spreadRadius: 2)],
            ),
            child: Portada(url: '${p?['miniatura'] ?? ''}', lado: 168, radio: 20),
          ),
        ),
        Text(p == null ? 'Aún no suena nada' : '${p['titulo'] ?? ''}',
            maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, height: 1.15, letterSpacing: -0.3)),
        if (p != null && '${p['artista'] ?? ''}'.isNotEmpty) ...[
          const SizedBox(height: 3),
          Text('${p['artista']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
        ],
        const SizedBox(height: 10),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          AvatarPerfil(nombre: d.visible, fotoUrl: d.fotoUrl, radio: 11),
          const SizedBox(width: 7),
          Flexible(
            child: Text(e.soyLocutor ? 'Tú pones la música · ${e.alcance.etiqueta}' : 'Pone la música ${d.visible}',
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12.5, color: C.texto2, fontWeight: FontWeight.w600)),
          ),
          const SizedBox(width: 8),
          Text(_hace(d.empezo), style: estiloDetalle),
        ]),
      ]),
    );
  }

  Widget _cabeceraCompacta() {
    final p = e.pista;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Esp.lado, 0, Esp.lado, 8),
      child: Row(children: [
        Portada(url: '${p?['miniatura'] ?? ''}', lado: 40, radio: 8),
        const SizedBox(width: 10),
        Expanded(child: Text(p == null ? 'Aún no suena nada' : '${p['titulo'] ?? ''}',
            maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800))),
      ]),
    );
  }

  /// Una línea de estado: señal perdida, «Volver al directo», o (locutor) quién escucha.
  Widget _estado() {
    Widget? hijo;
    if (!e.conectado) {
      hijo = const _Linea(icono: Icons.sync_rounded, texto: 'Reconectando…');
    } else if (e.senalPerdida) {
      hijo = const _Linea(icono: Icons.signal_cellular_connected_no_internet_0_bar_rounded,
          texto: 'Se cortó la señal del locutor. Esperando a que vuelva…', tono: rojoAire);
    } else if (!e.soyLocutor && !e.siguiendo) {
      hijo = Center(
        child: FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: rojoAire, foregroundColor: Colors.white),
          onPressed: e.volverAlDirecto,
          icon: const Icon(Icons.sensors_rounded),
          label: const Text('Volver al directo'),
        ),
      );
    } else if (e.soyLocutor) {
      hijo = Center(
        child: Wrap(spacing: 8, children: [
          OutlinedButton.icon(
            onPressed: _verOyentes,
            icon: const Icon(Icons.people_alt_rounded, size: 18),
            label: Text('Quién escucha (${e.oyentesAhora})'),
          ),
          OutlinedButton.icon(
            onPressed: _terminar,
            style: OutlinedButton.styleFrom(foregroundColor: rojoAire, side: const BorderSide(color: rojoAire)),
            icon: const Icon(Icons.stop_circle_rounded, size: 18),
            label: const Text('Terminar'),
          ),
        ]),
      );
    } else if (e.silenciado) {
      hijo = const _Linea(icono: Icons.voice_over_off_rounded, texto: 'Te silenciaron: escuchas, pero no puedes escribir.');
    }
    if (hijo == null) return const SizedBox(height: 4);
    return Padding(padding: const EdgeInsets.fromLTRB(Esp.lado, 0, Esp.lado, 8), child: hijo);
  }

  Widget _barra() {
    // el mini reproductor no se ve en esta pantalla (el armazón lo esconde): no hace falta dejarle sitio
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
        decoration: BoxDecoration(color: C.panel, border: Border(top: BorderSide(color: C.borde))),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (!e.silenciado)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final x in emojisEmisora)
                  Semantics(
                    button: true,
                    label: 'Reaccionar con $x',
                    child: InkResponse(
                      onTap: () => e.reaccionar(x),
                      radius: 22,
                      child: Padding(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                          child: Text(x, style: const TextStyle(fontSize: 23))),
                    ),
                  ),
              ]),
            ),
          Row(children: [
            IconButton(
              tooltip: 'Emojis',
              icon: const Icon(Icons.emoji_emotions_outlined),
              onPressed: e.silenciado ? null : () => elegirEmoji(context, (x) => insertarEnCampo(_campo, x)),
            ),
            Expanded(
              child: TextField(
                controller: _campo,
                enabled: !e.silenciado,
                minLines: 1,
                maxLines: 3,
                maxLength: MensajeEmisora.largo,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  hintText: e.silenciado ? 'No puedes escribir en este chat' : 'Escribe en el chat en vivo…',
                  counterText: '',
                  filled: true,
                  fillColor: C.superficie2,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
                ),
                onSubmitted: (_) => _enviar(),
              ),
            ),
            const SizedBox(width: 6),
            IconButton.filled(
              tooltip: 'Enviar',
              style: IconButton.styleFrom(backgroundColor: C.acento, foregroundColor: C.acentoTexto),
              onPressed: e.silenciado ? null : _enviar,
              icon: const Icon(Icons.send_rounded),
            ),
          ]),
        ]),
      ),
    );
  }
}

class _Linea extends StatelessWidget {
  const _Linea({required this.icono, required this.texto, this.tono});
  final IconData icono;
  final String texto;
  final Color? tono;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: (tono ?? C.superficie3).withValues(alpha: tono == null ? 1 : 0.14),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(children: [
          Icon(icono, size: 17, color: tono ?? C.texto2),
          const SizedBox(width: 8),
          Expanded(child: Text(texto, style: TextStyle(fontSize: 13, color: tono ?? C.texto2))),
        ]),
      );
}

/// Pantalla final: por qué terminó.
class _Terminada extends StatelessWidget {
  const _Terminada({required this.emisora});
  final EmisoraEnVivo emisora;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: C.fondo,
        appBar: AppBar(backgroundColor: C.fondo, title: Text(emisora.titulo)),
        body: Center(
          child: Vacio(
            icono: Icons.sensors_off_rounded,
            titulo: 'Fuera del aire',
            texto: emisora.textoFin ?? 'La emisora terminó.',
            alAccion: () => Navigator.of(context).maybePop(),
            textoAccion: 'Volver',
            iconoAccion: Icons.arrow_back_rounded,
          ),
        ),
      );
}

/// El chat en vivo.
class _ChatEmisora extends StatelessWidget {
  const _ChatEmisora({required this.emisora});
  final EmisoraEnVivo emisora;

  @override
  Widget build(BuildContext context) {
    final mensajes = emisora.chat;
    if (mensajes.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(emisora.soyLocutor ? 'Saluda a quienes te escuchan.' : 'Aún no hay mensajes. ¡Saluda! 👋',
              textAlign: TextAlign.center, style: estiloSecundario),
        ),
      );
    }
    return ListView.builder(
      reverse: true,
      padding: const EdgeInsets.fromLTRB(Esp.lado, 6, 70, 6),
      itemCount: mensajes.length,
      itemBuilder: (_, i) {
        final m = mensajes[mensajes.length - 1 - i];
        final mio = m.clave == emisora.miClave;
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Text.rich(
            TextSpan(children: [
              if (m.locutor)
                const WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: Padding(padding: EdgeInsets.only(right: 5), child: PastillaEnVivo(pequena: true)),
                ),
              TextSpan(
                text: mio ? 'Tú  ' : '${m.nombre}  ',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5,
                    color: m.locutor ? rojoAire : (mio ? C.acento : C.texto2)),
              ),
              TextSpan(text: m.texto, style: const TextStyle(fontSize: 14.5, height: 1.3, color: C.texto)),
            ]),
          ),
        );
      },
    );
  }
}

/// Quién escucha, visto por el locutor: silenciar o sacar de la emisora.
class _HojaOyentes extends StatefulWidget {
  const _HojaOyentes({required this.emisora});
  final EmisoraEnVivo emisora;

  @override
  State<_HojaOyentes> createState() => _HojaOyentesState();
}

class _HojaOyentesState extends State<_HojaOyentes> {
  List<OyenteEmisora>? _l;
  String? _error;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      final l = await widget.emisora.oyentes();
      if (mounted) setState(() => _l = l);
    } catch (_) {
      if (mounted) setState(() => _error = 'No se pudo cargar la lista. Revisa tu conexión.');
    }
  }

  Future<void> _accion(OyenteEmisora o, String accion) async {
    if (accion == 'expulsar' &&
        !await confirmar(context, 'Sacar de la emisora', '${o.nombre} dejará de oírte y no podrá volver a entrar.',
            si: 'Sacar')) {
      return;
    }
    final no = await widget.emisora.moderar(o.clave, accion);
    if (!mounted) return;
    if (no != null) _avisar(context, no);
    _cargar();
  }

  @override
  Widget build(BuildContext context) {
    final l = _l;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 4),
          child: Text('Quién escucha', style: estiloTituloSeccion),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 10),
          child: Text('Ves el nombre de tus amigos y de los perfiles públicos. El resto sale como «Oyente».',
              style: estiloSecundario),
        ),
        if (_error != null)
          Padding(padding: const EdgeInsets.all(20), child: Text(_error!, style: const TextStyle(color: C.error)))
        else if (l == null)
          const Padding(padding: EdgeInsets.all(30), child: Center(child: CircularProgressIndicator()))
        else if (l.isEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 10, 20, 30),
            child: Text('Aún no entra nadie. Comparte que estás en vivo.', style: estiloSecundario),
          )
        else
          Flexible(
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: 20), children: [
              for (final o in l)
                ListTile(
                  leading: AvatarPerfil(nombre: o.nombre, fotoUrl: o.fotoUrl, radio: 20),
                  title: Text(o.nombre, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(o.silenciado ? 'Silenciado en el chat' : (o.anonimo ? 'Perfil privado' : '@${o.usuario}'),
                      style: estiloSubTarjeta),
                  trailing: PopupMenuButton<String>(
                    tooltip: 'Opciones de ${o.nombre}',
                    onSelected: (a) => _accion(o, a),
                    itemBuilder: (_) => [
                      PopupMenuItem(
                          value: o.silenciado ? 'quitar_silencio' : 'silenciar',
                          child: Text(o.silenciado ? 'Dejar que escriba' : 'Silenciar en el chat')),
                      const PopupMenuItem(value: 'expulsar', child: Text('Sacar de la emisora')),
                    ],
                  ),
                ),
            ]),
          ),
      ]),
    );
  }
}

/// Un emoji que sube por el lado derecho y se desvanece.
class _EmojiSube extends StatefulWidget {
  const _EmojiSube({super.key, required this.flotante, required this.ancho, required this.alto,
      required this.alTerminar});
  final _Flotante flotante;
  final double ancho;
  final double alto;
  final VoidCallback alTerminar;

  @override
  State<_EmojiSube> createState() => _EmojiSubeState();
}

class _EmojiSubeState extends State<_EmojiSube> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2800))
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed) widget.alTerminar();
    })
    ..forward();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (_, _) {
          final t = Curves.easeOut.transform(_c.value);
          final y = widget.alto - 130 - t * widget.alto * 0.55;
          final x = widget.flotante.x * widget.ancho + sin(_c.value * pi * 3) * 14 - 18;
          final opacidad = _c.value < 0.65 ? 1.0 : (1 - (_c.value - 0.65) / 0.35);
          final escala = 0.6 + min(1.0, _c.value * 5) * 0.5;
          return Positioned(
            left: x,
            top: y,
            child: Opacity(
              opacity: opacidad.clamp(0.0, 1.0),
              child: Transform.scale(
                scale: escala,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(widget.flotante.emoji, style: const TextStyle(fontSize: 32)),
                  if (widget.flotante.nombre.isNotEmpty)
                    Text(widget.flotante.nombre, style: const TextStyle(fontSize: 10.5, color: C.texto2)),
                ]),
              ),
            ),
          );
        },
      );
}

// ==================================================================== anillo del avatar

/// El anillo rojo «EN VIVO» alrededor del avatar de un perfil, si esa persona está en el aire y
/// quien mira puede oírla. Tocar la etiqueta abre la emisora. Sin emisora, enseña [child] tal cual.
class AnilloEnVivo extends StatefulWidget {
  const AnilloEnVivo({super.key, required this.usuario, required this.child, this.servidor});
  final String usuario;
  final Widget child;

  /// Para pruebas: si no se da, el de la cuenta.
  final ServidorEmisoras? servidor;

  @override
  State<AnilloEnVivo> createState() => _AnilloEnVivoState();
}

class _AnilloEnVivoState extends State<AnilloEnVivo> with SingleTickerProviderStateMixin {
  EmisoraResumen? _e;
  ServidorEmisoras? _srv;
  // cada 45 s solo con el anillo a la vista y Caudal en primer plano
  late final Sondeo _refresco = Sondeo(const Duration(seconds: 45), _mirar);
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _refresco.seguirPantalla(context);
    if (_srv != null || widget.usuario.isEmpty) return;
    _srv = widget.servidor ?? servidorEmisorasDe(context);
    if (_srv == null) return;
    _mirar();
    _refresco.iniciar();
  }

  @override
  void didUpdateWidget(AnilloEnVivo old) {
    super.didUpdateWidget(old);
    if (old.usuario != widget.usuario) {
      _e = null;
      _mirar();
    }
  }

  Future<void> _mirar() async {
    final s = _srv;
    if (s == null || widget.usuario.isEmpty) return;
    try {
      final e = await s.de(widget.usuario);
      if (!mounted) return;
      setState(() => _e = e);
      if (e != null && !_c.isAnimating) _c.repeat(reverse: true);
      if (e == null) _c.stop();
    } catch (_) {}
  }

  @override
  void dispose() {
    _refresco.detener();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final e = _e;
    if (e == null) return widget.child;
    final quieto = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
      widget.child,
      Positioned.fill(
        child: IgnorePointer(
          child: AnimatedBuilder(
            animation: _c,
            builder: (_, _) {
              final v = quieto ? 1.0 : _c.value;
              return DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: rojoAire, width: 3.5),
                  boxShadow: [BoxShadow(color: rojoAire.withValues(alpha: 0.25 + 0.3 * v), blurRadius: 10 + 14 * v)],
                ),
              );
            },
          ),
        ),
      ),
      Positioned(
        bottom: 0,
        child: Semantics(
          button: true,
          label: 'En vivo: ${e.titulo}. Escuchar',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => EmisoraPagina.abrir(context, e.id, servidor: widget.servidor),
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(color: C.fondo, borderRadius: BorderRadius.circular(9)),
              child: const PastillaEnVivo(),
            ),
          ),
        ),
      ),
    ]);
  }
}
