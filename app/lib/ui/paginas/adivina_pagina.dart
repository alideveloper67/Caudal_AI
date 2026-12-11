import 'dart:async';

import 'package:flutter/material.dart';

import '../../nucleo/grupos.dart';
import '../../nucleo/juegos_musicales.dart';
import '../comunes.dart' show Portada;
import '../servicios.dart';
import '../tema.dart';
import 'jugar_pagina.dart';
import 'perfil_comun.dart';

/// «Adivina la canción»: el salón (modos, de dónde salen las canciones, lo que espera tu turno, el
/// ranking semanal) y la partida (fragmento de 5 s, 4 opciones, 15 s para responder).

/// Alguien o algo que se elige de una lista (un amigo, un grupo).
typedef Elegible = ({String id, String nombre, String foto, String detalle});

// ============================================================ el salón

class AdivinaPagina extends StatefulWidget {
  const AdivinaPagina({super.key, this.api, this.fragmento, this.amigos, this.grupos});

  /// Para las pruebas (en la app: la sesión de la cuenta, el reproductor, tus amigos y tus grupos).
  final JuegosApi? api;
  final FragmentoJuego? fragmento;
  final Future<List<Elegible>> Function()? amigos;
  final Future<List<Elegible>> Function()? grupos;

  @override
  State<AdivinaPagina> createState() => _AdivinaPaginaState();
}

class _AdivinaPaginaState extends State<AdivinaPagina> {
  JuegosApi? _api;
  bool _listo = false;
  FuenteAdivina _fuente = FuenteAdivina.popular;
  String _genero = 'urbano';
  MisPartidas _mias = const MisPartidas();
  RankingAdivina? _ranking;
  bool _verAmigos = false;
  bool _creando = false;
  bool _cargando = true;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_listo) return;
    _listo = true;
    _api = widget.api ?? juegosApiDe(context);
    Future.microtask(_cargar);
  }

  Future<void> _cargar() async {
    final api = _api;
    if (api == null) {
      if (mounted) setState(() => _cargando = false);
      return;
    }
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      final r = await Future.wait<Object>([api.mias(), api.ranking(amigos: _verAmigos)]);
      if (!mounted) return;
      setState(() {
        _mias = r[0] as MisPartidas;
        _ranking = r[1] as RankingAdivina;
      });
    } catch (e) {
      if (mounted) setState(() => _error = mensajeErrorJuego(e));
    }
    if (mounted) setState(() => _cargando = false);
  }

  Future<void> _cambiarRanking(bool amigos) async {
    if (amigos == _verAmigos) return;
    setState(() => _verAmigos = amigos);
    try {
      final r = await _api!.ranking(amigos: amigos);
      if (mounted && _verAmigos == amigos) setState(() => _ranking = r);
    } catch (e) {
      if (mounted) avisoJuego(context, mensajeErrorJuego(e));
    }
  }

  Future<List<Elegible>> _misAmigos() async {
    if (widget.amigos != null) return widget.amigos!();
    final s = socialDe(context);
    if (s == null) return const [];
    return [for (final a in await s.amigos()) (id: a.id, nombre: a.visible, foto: a.fotoUrl, detalle: '@${a.usuario}')];
  }

  Future<List<Elegible>> _misGrupos() async {
    if (widget.grupos != null) return widget.grupos!();
    final sesion = Caudal.leer(context).cuenta.sesion;
    if (sesion == null) return const [];
    return [
      for (final g in await Grupos(sesion).misGrupos())
        if (!g.cerrado) (id: g.id, nombre: g.nombre, foto: '', detalle: g.miembros == 1 ? '1 miembro' : '${g.miembros} miembros')
    ];
  }

  Future<void> _crear(ModoAdivina modo) async {
    final api = _api;
    if (api == null || _creando) return;
    String? rival, grupo;
    if (modo != ModoAdivina.solo) {
      final elegido = await _elegir(modo == ModoAdivina.duelo ? 'Reta a un amigo' : 'Partida para un grupo',
          modo == ModoAdivina.duelo ? _misAmigos : _misGrupos,
          vacio: modo == ModoAdivina.duelo
              ? 'Aún no tienes amigos en Caudal. Agrega a alguien desde «Amigos y solicitudes».'
              : 'Aún no estás en ningún grupo. Únete a uno desde Grupos.');
      if (elegido == null) return;
      if (modo == ModoAdivina.duelo) {
        rival = elegido.id;
      } else {
        grupo = elegido.id;
      }
    }
    setState(() => _creando = true);
    try {
      final p = await api.crearPartida(modo, fuente: _fuente, genero: _genero, rival: rival, grupo: grupo);
      if (!mounted || p == null) return;
      if (modo == ModoAdivina.duelo) avisoJuego(context, 'Reto enviado. Juega tu turno: tu amigo tiene 48 horas.');
      if (modo == ModoAdivina.grupo) avisoJuego(context, 'Partida creada: el grupo tiene 24 horas para jugarla.');
      await _jugar(p);
    } catch (e) {
      if (mounted) avisoJuego(context, mensajeErrorJuego(e));
    } finally {
      if (mounted) setState(() => _creando = false);
    }
  }

  Future<void> _jugar(PartidaAdivina p) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => AdivinaJuegoPagina(partida: p, api: _api!, fragmento: widget.fragmento)));
    if (mounted) unawaited(_cargar());
  }

  Future<void> _rechazar(PartidaAdivina p) async {
    try {
      await _api!.rechazar(p.id);
      if (mounted) avisoJuego(context, 'Duelo rechazado.');
      unawaited(_cargar());
    } catch (e) {
      if (mounted) avisoJuego(context, mensajeErrorJuego(e));
    }
  }

  Future<Elegible?> _elegir(String titulo, Future<List<Elegible>> Function() cargar, {required String vacio}) =>
      showModalBottomSheet<Elegible>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        backgroundColor: C.panel,
        builder: (_) => _HojaElegir(titulo: titulo, cargar: cargar, vacio: vacio),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: C.fondo,
        appBar: AppBar(title: const Text('Adivina la canción'), backgroundColor: C.fondo),
        body: _cuerpo(),
      );

  Widget _cuerpo() {
    if (_api == null && !_cargando) {
      return const Center(child: Padding(padding: EdgeInsets.all(Esp.xl),
          child: Text('Entra con tu cuenta para jugar.', style: estiloSecundario)));
    }
    return RefreshIndicator(
      onRefresh: _cargar,
      child: ListView(padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.xs, Esp.lado, 48), children: [
        _Cabecera(),
        const SizedBox(height: Esp.xl),
        const Text('¿De dónde salen las canciones?', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
        const SizedBox(height: Esp.s),
        Wrap(spacing: Esp.s, runSpacing: Esp.s, children: [
          for (final f in FuenteAdivina.values)
            ChoiceChip(
              label: Text(f.texto),
              selected: _fuente == f,
              selectedColor: ColorJuego.adivina.withValues(alpha: 0.28),
              onSelected: (_) => setState(() => _fuente = f),
            ),
        ]),
        if (_fuente == FuenteAdivina.genero) ...[
          const SizedBox(height: Esp.m),
          SizedBox(
            height: 40,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              for (final g in generosJuego.entries)
                Padding(
                  padding: const EdgeInsets.only(right: Esp.s),
                  child: ChoiceChip(
                    label: Text(g.value),
                    selected: _genero == g.key,
                    selectedColor: ColorJuego.adivina.withValues(alpha: 0.28),
                    onSelected: (_) => setState(() => _genero = g.key),
                  ),
                ),
            ]),
          ),
        ],
        const SizedBox(height: Esp.l),
        _BotonModo(icono: Icons.person_rounded, titulo: 'Jugar solo', detalle: '10 canciones a tu ritmo; suma al ranking',
            principal: true, ocupado: _creando, alTocar: () => _crear(ModoAdivina.solo)),
        const SizedBox(height: Esp.s),
        Row(children: [
          Expanded(child: _BotonModo(icono: Icons.sports_kabaddi_rounded, titulo: 'Retar a un amigo',
              detalle: 'Las mismas 10 para los dos', ocupado: _creando, alTocar: () => _crear(ModoAdivina.duelo))),
          const SizedBox(width: Esp.s),
          Expanded(child: _BotonModo(icono: Icons.groups_rounded, titulo: 'Para un grupo',
              detalle: 'Todo el grupo, 24 horas', ocupado: _creando, alTocar: () => _crear(ModoAdivina.grupo))),
        ]),
        if (_error != null) ...[
          const SizedBox(height: Esp.l),
          Text(_error!, style: const TextStyle(color: C.error)),
          TextButton(onPressed: _cargar, child: const Text('Reintentar')),
        ],
        if (_mias.pendientes.isNotEmpty) ...[
          const SizedBox(height: Esp.entreSecciones),
          const Text('Te esperan', style: estiloTituloSeccion),
          const SizedBox(height: Esp.s),
          for (final p in _mias.pendientes)
            _FilaPartida(partida: p, alJugar: () => _jugar(p),
                alRechazar: p.modo == ModoAdivina.duelo && !p.empece ? () => _rechazar(p) : null),
        ],
        const SizedBox(height: Esp.entreSecciones),
        Row(children: [
          const Expanded(child: Text('Ranking de la semana', style: estiloTituloSeccion)),
          SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: false, label: Text('Global')),
              ButtonSegment(value: true, label: Text('Amigos')),
            ],
            selected: {_verAmigos},
            onSelectionChanged: (s) => _cambiarRanking(s.first),
          ),
        ]),
        const SizedBox(height: Esp.xs),
        const Text('Suman tus 10 mejores partidas. El lunes, el podio gana su insignia.', style: estiloDetalle),
        const SizedBox(height: Esp.s),
        if (_ranking == null && _cargando)
          const Padding(padding: EdgeInsets.all(Esp.xl), child: Center(child: CircularProgressIndicator()))
        else if (_ranking == null || _ranking!.filas.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: Esp.l),
            child: Text('Nadie ha jugado todavía esta semana. ¡Estrena el ranking!', style: estiloSecundario),
          )
        else
          for (final f in _ranking!.filas) _FilaRanking(fila: f),
        if (_mias.recientes.where((p) => p.termine).isNotEmpty) ...[
          const SizedBox(height: Esp.entreSecciones),
          const Text('Tus últimas partidas', style: estiloTituloSeccion),
          const SizedBox(height: Esp.s),
          for (final p in _mias.recientes.where((p) => p.termine).take(8))
            _FilaPartida(partida: p, alJugar: () => _jugar(p)),
        ],
        if ((_ranking?.insignias ?? const []).isNotEmpty) ...[
          const SizedBox(height: Esp.entreSecciones),
          const Text('Tus insignias de Adivina', style: estiloTituloSeccion),
          const SizedBox(height: Esp.m),
          VitrinaJuegos(insignias: _ranking!.insignias),
        ],
      ]),
    );
  }
}

class _Cabecera extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(Esp.l),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          gradient: const LinearGradient(colors: [ColorJuego.adivinaHondo, Color(0xFF1B1030)],
              begin: Alignment.topLeft, end: Alignment.bottomRight),
        ),
        child: const Row(children: [
          BarrasOido(alto: 52, barras: 6),
          SizedBox(width: Esp.l),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('¿La reconoces?', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, letterSpacing: -0.5)),
              SizedBox(height: 4),
              Text('5 segundos de canción, 4 opciones y 15 segundos para elegir. Más rápido, más puntos; '
                  'aciertos seguidos, más todavía.', style: TextStyle(fontSize: 13, color: C.texto2, height: 1.3)),
            ]),
          ),
        ]),
      );
}

class _BotonModo extends StatelessWidget {
  const _BotonModo({required this.icono, required this.titulo, required this.detalle, required this.alTocar,
      this.principal = false, this.ocupado = false});
  final IconData icono;
  final String titulo, detalle;
  final VoidCallback alTocar;
  final bool principal, ocupado;

  @override
  Widget build(BuildContext context) => Material(
        color: principal ? ColorJuego.adivina : C.superficie,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: ocupado ? null : alTocar,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            child: Row(children: [
              Icon(icono, color: principal ? Colors.black : ColorJuego.adivina),
              const SizedBox(width: Esp.m),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(titulo, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900,
                      color: principal ? Colors.black : C.texto)),
                  Text(detalle, maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: principal ? Colors.black87 : C.texto2)),
                ]),
              ),
              if (principal && ocupado)
                const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.black)),
            ]),
          ),
        ),
      );
}

class _FilaPartida extends StatelessWidget {
  const _FilaPartida({required this.partida, required this.alJugar, this.alRechazar});
  final PartidaAdivina partida;
  final VoidCallback alJugar;
  final VoidCallback? alRechazar;

  @override
  Widget build(BuildContext context) {
    final p = partida;
    final icono = switch (p.modo) {
      ModoAdivina.duelo => Icons.sports_kabaddi_rounded,
      ModoAdivina.grupo => Icons.groups_rounded,
      ModoAdivina.solo => Icons.person_rounded,
    };
    final estado = p.termine
        ? '${p.misAciertos} de ${p.total} · ${p.misPuntos} puntos${switch (p.resultado) {
            'ganaste' => ' · Ganaste',
            'perdiste' => ' · Perdiste',
            'empate' => ' · Empate',
            _ => p.modo == ModoAdivina.duelo ? ' · Esperando a tu rival' : '',
          }}'
        : '${p.fuenteTexto} · ${textoQueda(p.vence)}';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(backgroundColor: ColorJuego.adivina.withValues(alpha: 0.18), child: Icon(icono, color: ColorJuego.adivina)),
      title: Text(p.titulo, maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloTituloFila),
      subtitle: Text(estado, style: estiloSecundario),
      onTap: alJugar,
      trailing: p.termine
          ? const Icon(Icons.chevron_right_rounded, color: C.texto3)
          : Row(mainAxisSize: MainAxisSize.min, children: [
              if (alRechazar != null) TextButton(onPressed: alRechazar, child: const Text('Rechazar')),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: ColorJuego.adivina, foregroundColor: Colors.black),
                onPressed: alJugar,
                child: const Text('Jugar'),
              ),
            ]),
    );
  }
}

class _FilaRanking extends StatelessWidget {
  const _FilaRanking({required this.fila});
  final FilaRanking fila;

  @override
  Widget build(BuildContext context) {
    final f = fila;
    final medalla = switch (f.puesto) { 1 => const Color(0xFFFFD34D), 2 => const Color(0xFFCFD8E3), 3 => const Color(0xFFE0995E), _ => null };
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 3),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: f.persona.yo ? ColorJuego.adivina.withValues(alpha: 0.14) : C.superficie,
        borderRadius: BorderRadius.circular(14),
        border: f.persona.yo ? Border.all(color: ColorJuego.adivina.withValues(alpha: 0.6)) : null,
      ),
      child: Row(children: [
        SizedBox(
          width: 32,
          child: Text('${f.puesto}', textAlign: TextAlign.center,
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: medalla ?? C.texto2)),
        ),
        const SizedBox(width: Esp.s),
        f.persona.anonimo
            ? CircleAvatar(radius: 17, backgroundColor: C.superficie3, child: const Icon(Icons.headphones_rounded, size: 18, color: C.texto2))
            : AvatarPerfil(nombre: f.persona.visible, fotoUrl: f.persona.fotoUrl ?? '', radio: 17),
        const SizedBox(width: Esp.m),
        Expanded(
          child: Text(f.persona.yo ? '${f.persona.visible} (tú)' : f.persona.visible, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.w700, color: f.persona.anonimo ? C.texto2 : C.texto)),
        ),
        Text('${f.puntos}', style: const TextStyle(fontWeight: FontWeight.w900, fontFeatures: [FontFeature.tabularFigures()])),
        const Text(' pts', style: estiloDetalle),
      ]),
    );
  }
}

class _HojaElegir extends StatelessWidget {
  const _HojaElegir({required this.titulo, required this.cargar, required this.vacio});
  final String titulo;
  final Future<List<Elegible>> Function() cargar;
  final String vacio;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: FutureBuilder<List<Elegible>>(
          future: cargar(),
          builder: (ctx, s) {
            final l = s.data;
            return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(padding: const EdgeInsets.fromLTRB(Esp.lado, 0, Esp.lado, Esp.s),
                  child: Text(titulo, style: estiloTituloSeccion)),
              if (s.connectionState != ConnectionState.done)
                const Padding(padding: EdgeInsets.all(Esp.xl), child: Center(child: CircularProgressIndicator()))
              else if (s.hasError)
                const Padding(padding: EdgeInsets.all(Esp.lado),
                    child: Text('No pudimos cargar la lista. Revisa tu internet y vuelve a probar.', style: estiloSecundario))
              else if (l == null || l.isEmpty)
                Padding(padding: const EdgeInsets.all(Esp.lado), child: Text(vacio, style: estiloSecundario))
              else
                Flexible(
                  child: ListView(shrinkWrap: true, children: [
                    for (final e in l)
                      ListTile(
                        leading: AvatarPerfil(nombre: e.nombre, fotoUrl: e.foto, radio: 20),
                        title: Text(e.nombre, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: e.detalle.isEmpty ? null : Text(e.detalle, style: estiloSecundario),
                        onTap: () => Navigator.of(ctx).pop(e),
                      ),
                  ]),
                ),
              const SizedBox(height: Esp.l),
            ]);
          },
        ),
      );
}

// ============================================================ la partida

enum _Fase { cargando, escuchando, eligiendo, revelado, fin, error }

class AdivinaJuegoPagina extends StatefulWidget {
  const AdivinaJuegoPagina({super.key, required this.partida, required this.api, this.fragmento});
  final PartidaAdivina partida;
  final JuegosApi api;
  final FragmentoJuego? fragmento;

  @override
  State<AdivinaJuegoPagina> createState() => _AdivinaJuegoPaginaState();
}

class _AdivinaJuegoPaginaState extends State<AdivinaJuegoPagina> with SingleTickerProviderStateMixin {
  _Fase _fase = _Fase.cargando;
  PreguntaAdivina? _pregunta;
  OpcionesAdivina? _opciones;
  ResultadoRespuesta? _resultado;
  PartidaAdivina? _final;
  String _error = '';
  bool _sinSonido = false;
  bool _respondiendo = false;
  final _marcador = MarcadorAdivina();
  FragmentoJuego? _frag;
  late final AnimationController _reloj = AnimationController(vsync: this, duration: ReglasAdivina.limite)
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed && _fase == _Fase.eligiendo) unawaited(_responder(null));
    });
  int _turno = 0;

  @override
  void initState() {
    super.initState();
    final p = widget.partida;
    _marcador
      ..puntos = p.misPuntos
      ..aciertos = p.misAciertos
      ..respondidas = p.misRespondidas;
    if (p.termine || !p.abierta) {
      _final = p;
      _fase = _Fase.fin;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // motor aparte: la canción no sale en la notificación ni entra al historial (ver FragmentoAparte)
    _frag ??= widget.fragmento ?? FragmentoAparte.de(context);
    if (_fase == _Fase.cargando && _turno == 0) Future.microtask(_siguiente);
  }

  @override
  void dispose() {
    _turno++;
    _reloj.dispose();
    _frag?.parar();
    super.dispose();
  }

  Future<void> _siguiente() async {
    final turno = ++_turno;
    setState(() {
      _fase = _Fase.cargando;
      _opciones = null;
      _resultado = null;
      _sinSonido = false;
    });
    try {
      final t = await widget.api.pregunta(widget.partida.id);
      if (!mounted || turno != _turno) return;
      if (t == null) throw const ErrorJuego('No pudimos traer la pregunta. Vuelve a intentarlo.');
      if (t.fin) {
        final f = t.partida ?? await widget.api.partida(widget.partida.id);
        if (!mounted) return;
        setState(() {
          _final = f;
          _fase = _Fase.fin;
        });
        return;
      }
      setState(() {
        _pregunta = t.pregunta;
        _fase = _Fase.escuchando;
      });
      await _sonar(turno);
    } catch (e) {
      if (mounted && turno == _turno) {
        setState(() {
          _error = mensajeErrorJuego(e);
          _fase = _Fase.error;
        });
      }
    }
  }

  /// Suena el fragmento; en cuanto empieza, se piden las opciones (desde ahí corre el tiempo).
  Future<void> _sonar(int turno) async {
    final q = _pregunta;
    if (q == null) return;
    final f = _frag;
    var pedidas = false;
    Future<void> pedir() async {
      if (pedidas || turno != _turno) return;
      pedidas = true;
      await _pedirOpciones(turno);
    }

    if (f == null) {
      await pedir();
      return;
    }
    final ok = await f.sonar(q.pista.comoPista(), q.inicio, q.fragmento, alEmpezar: () => unawaited(pedir()));
    if (!mounted || turno != _turno) return;
    if (!ok && !pedidas) setState(() => _sinSonido = true);
    await pedir();
  }

  Future<void> _pedirOpciones(int turno) async {
    final q = _pregunta;
    if (q == null) return;
    try {
      final o = await widget.api.opciones(widget.partida.id, q.n);
      if (!mounted || turno != _turno || o == null) return;
      setState(() {
        _opciones = o;
        _fase = _Fase.eligiendo;
      });
      final total = ReglasAdivina.limite.inMilliseconds;
      _reloj.value = 1 - (o.restante.inMilliseconds / total).clamp(0.0, 1.0);
      unawaited(_reloj.forward());
    } catch (e) {
      if (mounted && turno == _turno) {
        setState(() {
          _error = mensajeErrorJuego(e);
          _fase = _Fase.error;
        });
      }
    }
  }

  Future<void> _otraVez() async {
    final q = _pregunta;
    final f = _frag;
    if (q == null || f == null) return;
    unawaited(f.sonar(q.pista.comoPista(), q.inicio, q.fragmento));
  }

  Future<void> _responder(int? opcion) async {
    final q = _pregunta;
    if (q == null || _respondiendo || _fase != _Fase.eligiendo) return;
    _respondiendo = true;
    _reloj.stop();
    try {
      final r = await widget.api.responder(widget.partida.id, q.n, opcion);
      if (!mounted || r == null) return;
      _marcador.anotar(r);
      setState(() {
        _resultado = r;
        _fase = _Fase.revelado;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = mensajeErrorJuego(e);
          _fase = _Fase.error;
        });
      }
    } finally {
      _respondiendo = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _pregunta;
    return Scaffold(
      backgroundColor: C.fondo,
      appBar: AppBar(
        backgroundColor: C.fondo,
        title: Text(_fase == _Fase.fin ? 'Resultado' : widget.partida.titulo),
        actions: [
          if (_fase != _Fase.fin)
            Padding(
              padding: const EdgeInsets.only(right: Esp.lado),
              child: Center(child: Text('${_marcador.puntos} pts',
                  style: const TextStyle(fontWeight: FontWeight.w900, color: ColorJuego.adivina))),
            ),
        ],
      ),
      body: SafeArea(
        child: AnimatedSwitcher(
          duration: Mov.normal,
          child: KeyedSubtree(
            key: ValueKey('${_fase.name}-${q?.n}'),
            child: switch (_fase) {
              _Fase.cargando => const Center(child: CircularProgressIndicator()),
              _Fase.error => _vistaError(),
              _Fase.fin => _VistaFinal(partida: _final ?? widget.partida, marcador: _marcador),
              _ => _vistaPregunta(),
            },
          ),
        ),
      ),
    );
  }

  Widget _vistaError() => Center(
        child: Padding(
          padding: const EdgeInsets.all(Esp.xl),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.cloud_off_rounded, size: 44, color: C.texto3),
            const SizedBox(height: Esp.m),
            Text(_error, textAlign: TextAlign.center, style: estiloSecundario),
            const SizedBox(height: Esp.l),
            FilledButton(onPressed: _siguiente, child: const Text('Seguir')),
          ]),
        ),
      );

  Widget _vistaPregunta() {
    final q = _pregunta!;
    final o = _opciones;
    final r = _resultado;
    return ListView(padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.s, Esp.lado, Esp.xl), children: [
      // progreso: un punto por pregunta
      Row(children: [
        for (var i = 1; i <= q.total; i++)
          Expanded(
            child: Container(
              height: 5,
              margin: const EdgeInsets.symmetric(horizontal: 2),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(3),
                color: i < q.n || (i == q.n && r != null)
                    ? ColorJuego.adivina
                    : i == q.n
                        ? ColorJuego.adivina.withValues(alpha: 0.45)
                        : C.superficie3,
              ),
            ),
          ),
      ]),
      const SizedBox(height: Esp.s),
      Text('Canción ${q.n} de ${q.total}${_marcador.racha >= 2 ? '  ·  racha de ${_marcador.racha} 🔥' : ''}',
          style: estiloSecundario),
      const SizedBox(height: Esp.xl),
      Center(child: _Oido(reloj: _reloj, escuchando: _fase == _Fase.escuchando, resultado: r)),
      const SizedBox(height: Esp.l),
      Center(
        child: Text(
          switch (_fase) {
            _Fase.escuchando => 'Escucha…',
            _Fase.eligiendo => _frag == null
                ? 'Aquí no podemos sonar el fragmento sin delatar la canción. Juega desde la app de Caudal.'
                : _sinSonido ? 'No pudimos sonar el fragmento. Elige igual o vuelve a escucharlo.' : '¿Cuál suena?',
            _ => r == null ? '' : r.correcta ? '¡Acertaste! +${r.puntos}' : (r.elegida == null ? 'Se acabó el tiempo' : 'Era otra'),
          },
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900,
              color: r == null ? C.texto : (r.correcta ? C.exito : C.error)),
        ),
      ),
      const SizedBox(height: Esp.xl),
      if (o != null)
        for (final (i, op) in o.opciones.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: Esp.s),
            child: _BotonOpcion(
              letra: String.fromCharCode(65 + i),
              opcion: op,
              estado: r == null
                  ? _EstadoOpcion.libre
                  : i == r.correctaIdx
                      ? _EstadoOpcion.correcta
                      : i == r.elegida
                          ? _EstadoOpcion.mala
                          : _EstadoOpcion.apagada,
              alTocar: _fase == _Fase.eligiendo ? () => _responder(i) : null,
            ),
          )
      else
        const SizedBox(height: 4 * 64),
      const SizedBox(height: Esp.s),
      if (_fase == _Fase.eligiendo)
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          TextButton.icon(onPressed: _otraVez, icon: const Icon(Icons.replay_rounded), label: const Text('Otra vez')),
          TextButton(onPressed: () => _responder(null), child: const Text('No sé')),
        ]),
      if (_fase == _Fase.revelado && r != null) ...[
        if (r.cancion != null)
          Container(
            padding: const EdgeInsets.all(Esp.m),
            decoration: BoxDecoration(color: C.superficie, borderRadius: BorderRadius.circular(16)),
            child: Row(children: [
              Portada(url: r.cancion!.miniatura, lado: 52, radio: 10),
              const SizedBox(width: Esp.m),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(r.cancion!.titulo, maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloTituloFila),
                  Text(r.cancion!.artista, maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
                ]),
              ),
              if (r.correcta) Text('${(r.ms / 1000).toStringAsFixed(1)} s', style: estiloDetalle),
            ]),
          ),
        const SizedBox(height: Esp.l),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: ColorJuego.adivina, foregroundColor: Colors.black,
              minimumSize: const Size.fromHeight(52)),
          onPressed: _siguiente,
          child: Text(r.fin ? 'Ver resultado' : 'Siguiente canción'),
        ),
      ],
    ]);
  }
}

/// El círculo central: barras que bailan mientras suena y un aro que se vacía con el tiempo.
class _Oido extends StatelessWidget {
  const _Oido({required this.reloj, required this.escuchando, this.resultado});
  final Animation<double> reloj;
  final bool escuchando;
  final ResultadoRespuesta? resultado;

  @override
  Widget build(BuildContext context) {
    final r = resultado;
    final color = r == null ? ColorJuego.adivina : (r.correcta ? C.exito : C.error);
    return SizedBox(
      width: 150,
      height: 150,
      child: Stack(alignment: Alignment.center, children: [
        Container(
          width: 150,
          height: 150,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(colors: [color.withValues(alpha: 0.32), color.withValues(alpha: 0.04)]),
          ),
        ),
        if (!escuchando && r == null)
          AnimatedBuilder(
            animation: reloj,
            builder: (_, _) => SizedBox(
              width: 138,
              height: 138,
              child: CircularProgressIndicator(
                value: 1 - reloj.value,
                strokeWidth: 7,
                strokeCap: StrokeCap.round,
                color: Color.lerp(ColorJuego.adivina, C.error, reloj.value)!,
                backgroundColor: C.superficie3,
              ),
            ),
          ),
        if (r == null)
          BarrasOido(alto: 56, barras: 5, activo: escuchando, color: color)
        else
          Icon(r.correcta ? Icons.check_rounded : Icons.close_rounded, size: 72, color: color),
        if (!escuchando && r == null)
          Positioned(
            bottom: 26,
            child: AnimatedBuilder(
              animation: reloj,
              builder: (_, _) => Text(
                '${((1 - reloj.value) * ReglasAdivina.limite.inSeconds).ceil()}',
                style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13, color: C.texto2),
              ),
            ),
          ),
      ]),
    );
  }
}

enum _EstadoOpcion { libre, correcta, mala, apagada }

class _BotonOpcion extends StatelessWidget {
  const _BotonOpcion({required this.letra, required this.opcion, required this.estado, this.alTocar});
  final String letra;
  final OpcionAdivina opcion;
  final _EstadoOpcion estado;
  final VoidCallback? alTocar;

  @override
  Widget build(BuildContext context) {
    final (fondo, borde) = switch (estado) {
      _EstadoOpcion.correcta => (C.exito.withValues(alpha: 0.22), C.exito),
      _EstadoOpcion.mala => (C.error.withValues(alpha: 0.2), C.error),
      _EstadoOpcion.apagada => (C.superficie, C.borde),
      _EstadoOpcion.libre => (C.superficie2, C.borde),
    };
    return AnimatedOpacity(
      duration: Mov.normal,
      opacity: estado == _EstadoOpcion.apagada ? 0.5 : 1,
      child: Material(
        color: fondo,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: borde, width: 1.4)),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: alTocar,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(children: [
                Container(
                  width: 30,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: ColorJuego.adivina.withValues(alpha: 0.18), shape: BoxShape.circle),
                  child: Text(letra, style: const TextStyle(fontWeight: FontWeight.w900, color: ColorJuego.adivina)),
                ),
                const SizedBox(width: Esp.m),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(opcion.titulo, maxLines: 2, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                    if (opcion.artista.isNotEmpty)
                      Text(opcion.artista, maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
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

class _VistaFinal extends StatelessWidget {
  const _VistaFinal({required this.partida, required this.marcador});
  final PartidaAdivina partida;
  final MarcadorAdivina marcador;

  @override
  Widget build(BuildContext context) {
    final p = partida;
    final aciertos = p.termine ? p.misAciertos : marcador.aciertos;
    final puntos = p.termine ? p.misPuntos : marcador.puntos;
    final titular = switch (p.resultado) {
      'ganaste' => '¡Ganaste el duelo!',
      'perdiste' => 'Perdiste el duelo',
      'empate' => p.rechace || p.jugadores.any((j) => j.rechazado) ? 'Duelo rechazado' : 'Empate',
      _ => MarcadorAdivina.frase(aciertos, p.total),
    };
    return ListView(padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.l, Esp.lado, Esp.xl), children: [
      Container(
        padding: const EdgeInsets.all(Esp.xl),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          gradient: const LinearGradient(colors: [ColorJuego.adivinaHondo, Color(0xFF1B1030)],
              begin: Alignment.topLeft, end: Alignment.bottomRight),
        ),
        child: Column(children: [
          Text(titular, textAlign: TextAlign.center, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
          const SizedBox(height: Esp.m),
          Text('$puntos', style: const TextStyle(fontSize: 56, fontWeight: FontWeight.w900, color: ColorJuego.adivina, height: 1)),
          const Text('puntos', style: estiloSecundario),
          const SizedBox(height: Esp.m),
          Text('$aciertos de ${p.total} canciones', style: const TextStyle(fontWeight: FontWeight.w800)),
        ]),
      ),
      if (p.modo == ModoAdivina.duelo && !p.resuelto && p.termine) ...[
        const SizedBox(height: Esp.l),
        Text('Esperando a ${p.creador.yo ? (p.rival?.visible ?? 'tu rival') : p.creador.visible}. '
            'Cuando juegue, aquí verás quién ganó.', style: estiloSecundario, textAlign: TextAlign.center),
      ],
      if (p.jugadores.length > 1) ...[
        const SizedBox(height: Esp.xl),
        const Text('Resultados', style: estiloTituloSeccion),
        const SizedBox(height: Esp.s),
        for (final (i, j) in p.jugadores.indexed)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: AvatarPerfil(nombre: j.persona.visible, fotoUrl: j.persona.fotoUrl ?? '', radio: 18),
            title: Text('${i + 1}. ${j.persona.visible}${j.yo ? ' (tú)' : ''}', maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(j.rechazado
                ? 'Rechazó el duelo'
                : j.terminado
                    ? '${j.aciertos} aciertos · ${(j.msTotal / 1000).toStringAsFixed(1)} s en total'
                    : 'Va por la ${j.respondidas} de ${p.total}', style: estiloSecundario),
            trailing: Text('${j.puntos}', style: const TextStyle(fontWeight: FontWeight.w900)),
          ),
      ],
      if (p.respuestas.isNotEmpty) ...[
        const SizedBox(height: Esp.xl),
        const Text('Las canciones', style: estiloTituloSeccion),
        const SizedBox(height: Esp.s),
        for (final r in p.respuestas)
          if (r.cancion != null)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Portada(url: r.cancion!.miniatura, lado: 44, radio: 8),
              title: Text(r.cancion!.titulo, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(r.cancion!.artista, maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
              trailing: r.correcta
                  ? Text('+${r.puntos}', style: const TextStyle(color: C.exito, fontWeight: FontWeight.w900))
                  : const Icon(Icons.close_rounded, color: C.error),
              onTap: () {
                try {
                  Caudal.leer(context).reproducirPista(context, r.cancion!.comoPista());
                } catch (_) {}
              },
            ),
      ],
      const SizedBox(height: Esp.xl),
      FilledButton(
        style: FilledButton.styleFrom(backgroundColor: ColorJuego.adivina, foregroundColor: Colors.black,
            minimumSize: const Size.fromHeight(52)),
        onPressed: () => Navigator.of(context).maybePop(),
        child: const Text('Volver al salón'),
      ),
    ]);
  }
}
