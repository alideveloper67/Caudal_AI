import 'dart:async';

import 'package:flutter/material.dart';

import '../../nucleo/grupos.dart';
import '../../nucleo/juegos_musicales.dart';
import '../comunes.dart' show Portada;
import '../servicios.dart';
import '../tema.dart';
import 'jugar_pagina.dart';
import 'perfil_comun.dart';

/// «Adivina la canción»: el salón (dificultad, de dónde salen las canciones, modos, lo que espera tu
/// turno, el ranking semanal) y la partida (un fragmento de 12, 8 o 5 s según la dificultad, 4 opciones,
/// 15 s para responder).
///
/// Diseño: el salón abre con un bloque de color entero (el ciruela del juego) con todo lo necesario para
/// empezar; la partida es una sola superficie de ese color, con el disco en el centro (escucha → cuenta
/// atrás → carátula de la respuesta) y las cuatro opciones grandes debajo.

/// Alguien o algo que se elige de una lista (un amigo, un grupo).
typedef Elegible = ({String id, String nombre, String foto, String detalle});

// ============================================================ piezas comunes

/// La dificultad en pequeño: tres rayitas (llenas según el nivel) y su nombre.
class ChipDificultad extends StatelessWidget {
  const ChipDificultad({super.key, required this.dificultad, this.sobreColor = false});
  final DificultadAdivina dificultad;

  /// ¿Va sobre el fondo de color del juego? (si no, sobre el oscuro de siempre)
  final bool sobreColor;

  @override
  Widget build(BuildContext context) {
    final tinta = sobreColor ? Colors.white : ColorJuego.adivina;
    return Semantics(
      label: 'Dificultad ${dificultad.texto}',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(8, 4, 10, 4),
        decoration: BoxDecoration(
          color: tinta.withValues(alpha: sobreColor ? 0.12 : 0.14),
          borderRadius: BorderRadius.circular(99),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          NivelDificultad(nivel: dificultad.nivel, color: tinta),
          const SizedBox(width: 6),
          Text(dificultad.texto, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: tinta, height: 1.1)),
        ]),
      ),
    );
  }
}

/// Tres rayitas de alturas crecientes; las primeras [nivel] llenas.
class NivelDificultad extends StatelessWidget {
  const NivelDificultad({super.key, required this.nivel, required this.color, this.alto = 12});
  final int nivel;
  final Color color;
  final double alto;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (var i = 1; i <= 3; i++)
          Container(
            width: alto * 0.28,
            height: alto * (0.45 + 0.275 * (i - 1)),
            margin: EdgeInsets.only(left: i == 1 ? 0 : alto * 0.16),
            decoration: BoxDecoration(
              color: i <= nivel ? color : color.withValues(alpha: 0.25),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
      ]);
}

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
  /// La última dificultad elegida (mientras la app está abierta).
  static DificultadAdivina _ultima = DificultadAdivina.normal;

  JuegosApi? _api;
  bool _listo = false;
  FuenteAdivina _fuente = FuenteAdivina.popular;
  String _genero = 'urbano';
  DificultadAdivina _dificultad = _ultima;
  MisPartidas _mias = const MisPartidas();
  RankingAdivina? _ranking;
  bool _verAmigos = false;
  ModoAdivina? _creando;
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
    if (api == null || _creando != null) return;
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
    setState(() => _creando = modo);
    try {
      final p = await api.crearPartida(modo, fuente: _fuente, genero: _genero, rival: rival, grupo: grupo,
          dificultad: _dificultad);
      if (!mounted || p == null) return;
      final d = p.dificultad.texto.toLowerCase();
      if (modo == ModoAdivina.duelo) avisoJuego(context, 'Reto en $d enviado. Juega tu turno: tu amigo tiene 48 horas.');
      if (modo == ModoAdivina.grupo) avisoJuego(context, 'Partida en $d creada: el grupo tiene 24 horas para jugarla.');
      await _jugar(p);
    } catch (e) {
      if (mounted) avisoJuego(context, mensajeErrorJuego(e));
    } finally {
      if (mounted) setState(() => _creando = null);
    }
  }

  Future<void> _jugar(PartidaAdivina p) async {
    await Navigator.of(context).push(PageRouteBuilder<void>(
      transitionDuration: Mov.entrada,
      reverseTransitionDuration: Mov.normal,
      pageBuilder: (_, _, _) => AdivinaJuegoPagina(partida: p, api: _api!, fragmento: widget.fragmento),
      transitionsBuilder: (_, a, _, hijo) => FadeTransition(
        opacity: CurvedAnimation(parent: a, curve: Mov.curva),
        child: hijo,
      ),
    ));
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
        _BloqueJugar(
          dificultad: _dificultad,
          fuente: _fuente,
          genero: _genero,
          creando: _creando,
          alDificultad: (d) => setState(() => _dificultad = _ultima = d),
          alFuente: (f) => setState(() => _fuente = f),
          alGenero: (g) => setState(() => _genero = g),
          alCrear: _crear,
        ),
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

/// El bloque de color entero del salón: qué tan difícil, de dónde salen las canciones y con quién.
class _BloqueJugar extends StatelessWidget {
  const _BloqueJugar({required this.dificultad, required this.fuente, required this.genero, required this.creando,
      required this.alDificultad, required this.alFuente, required this.alGenero, required this.alCrear});
  final DificultadAdivina dificultad;
  final FuenteAdivina fuente;
  final String genero;
  final ModoAdivina? creando;
  final ValueChanged<DificultadAdivina> alDificultad;
  final ValueChanged<FuenteAdivina> alFuente;
  final ValueChanged<String> alGenero;
  final ValueChanged<ModoAdivina> alCrear;

  static const _etiqueta = TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Color(0xFFF6C9DD), letterSpacing: 0.1);

  @override
  Widget build(BuildContext context) {
    Widget chip(String texto, bool sel, VoidCallback alTocar) => ChoiceChip(
          label: Text(texto),
          selected: sel,
          showCheckmark: false,
          labelStyle: TextStyle(fontWeight: FontWeight.w700, color: sel ? ColorJuego.adivinaFondo : Colors.white),
          backgroundColor: Colors.white.withValues(alpha: 0.08),
          selectedColor: Colors.white,
          side: BorderSide.none,
          shape: const StadiumBorder(),
          onSelected: (_) => alTocar(),
        );
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 18),
      decoration: BoxDecoration(color: ColorJuego.adivinaFondo, borderRadius: BorderRadius.circular(28)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Expanded(
            child: Text('¿La reconoces?',
                style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900, letterSpacing: -0.6, height: 1.05, color: Colors.white)),
          ),
          BarrasOido(alto: 30, barras: 5),
        ]),
        const SizedBox(height: 6),
        const Text('10 canciones, 4 opciones y 15 segundos para elegir. Más rápido, más puntos.',
            style: TextStyle(fontSize: 14, color: Color(0xFFE9BCD0), height: 1.35)),
        const SizedBox(height: Esp.xl),
        const Text('Dificultad', style: _etiqueta),
        const SizedBox(height: Esp.s),
        _SelectorDificultad(valor: dificultad, alCambiar: alDificultad),
        const SizedBox(height: Esp.l),
        const Text('Canciones', style: _etiqueta),
        const SizedBox(height: Esp.s),
        Wrap(spacing: Esp.s, runSpacing: Esp.s, children: [
          for (final f in FuenteAdivina.values) chip(f.texto, fuente == f, () => alFuente(f)),
        ]),
        if (fuente == FuenteAdivina.genero) ...[
          const SizedBox(height: Esp.s),
          SizedBox(
            height: 40,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              for (final g in generosJuego.entries)
                Padding(padding: const EdgeInsets.only(right: Esp.s), child: chip(g.value, genero == g.key, () => alGenero(g.key))),
            ]),
          ),
        ],
        const SizedBox(height: Esp.xl),
        SizedBox(
          height: 56,
          child: FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: ColorJuego.adivina,
              foregroundColor: ColorJuego.adivinaFondo,
              disabledBackgroundColor: ColorJuego.adivina.withValues(alpha: 0.5),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
              textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
            ),
            onPressed: creando == null ? () => alCrear(ModoAdivina.solo) : null,
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              if (creando == ModoAdivina.solo)
                const Padding(
                  padding: EdgeInsets.only(right: 10),
                  child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.4, color: ColorJuego.adivinaFondo)),
                ),
              const Text('Jugar solo'),
            ]),
          ),
        ),
        const SizedBox(height: Esp.s),
        Row(children: [
          Expanded(child: _BotonSecundario(icono: Icons.sports_kabaddi_rounded, texto: 'Retar a un amigo',
              ocupado: creando == ModoAdivina.duelo, alTocar: creando == null ? () => alCrear(ModoAdivina.duelo) : null)),
          const SizedBox(width: Esp.s),
          Expanded(child: _BotonSecundario(icono: Icons.groups_rounded, texto: 'Para un grupo',
              ocupado: creando == ModoAdivina.grupo, alTocar: creando == null ? () => alCrear(ModoAdivina.grupo) : null)),
        ]),
        const SizedBox(height: 6),
        const Text('En un duelo o un grupo, todos juegan la misma dificultad.',
            textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: Color(0xFFD9A6BE))),
      ]),
    );
  }
}

/// Tres filas para elegir: rayitas, nombre, segundos y una línea que explica cada una.
class _SelectorDificultad extends StatelessWidget {
  const _SelectorDificultad({required this.valor, required this.alCambiar});
  final DificultadAdivina valor;
  final ValueChanged<DificultadAdivina> alCambiar;

  @override
  Widget build(BuildContext context) => Column(children: [
        for (final d in DificultadAdivina.values)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Semantics(
              inMutuallyExclusiveGroup: true,
              checked: d == valor,
              button: true,
              child: Material(
                color: d == valor ? Colors.white : Colors.white.withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(16),
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => alCambiar(d),
                  child: AnimatedContainer(
                    duration: Mov.rapido,
                    padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
                    child: Row(children: [
                      NivelDificultad(nivel: d.nivel, alto: 18,
                          color: d == valor ? ColorJuego.adivinaHondo : Colors.white),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(d.texto, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w900,
                              color: d == valor ? ColorJuego.adivinaFondo : Colors.white)),
                          const SizedBox(height: 1),
                          Text(d.detalle, style: TextStyle(fontSize: 12.5, height: 1.3,
                              color: d == valor ? const Color(0xFF5A3048) : const Color(0xFFE3B3C9))),
                        ]),
                      ),
                      const SizedBox(width: Esp.s),
                      Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                        Text('${d.segundos} s', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: d == valor ? ColorJuego.adivinaFondo : Colors.white)),
                        if (d.puntosTexto.isNotEmpty)
                          Text(d.puntosTexto, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700,
                              color: d == valor ? const Color(0xFF7A3A5C) : const Color(0xFFD9A6BE))),
                      ]),
                    ]),
                  ),
                ),
              ),
            ),
          ),
      ]);
}

class _BotonSecundario extends StatelessWidget {
  const _BotonSecundario({required this.icono, required this.texto, required this.alTocar, this.ocupado = false});
  final IconData icono;
  final String texto;
  final VoidCallback? alTocar;
  final bool ocupado;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 50,
        child: OutlinedButton(
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.white,
            side: BorderSide(color: Colors.white.withValues(alpha: 0.28)),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
          ),
          onPressed: alTocar,
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            ocupado
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : Icon(icono, size: 18),
            const SizedBox(width: 8),
            Flexible(child: Text(texto, maxLines: 1, overflow: TextOverflow.ellipsis)),
          ]),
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
    final fila = Row(children: [
          CircleAvatar(radius: 21, backgroundColor: ColorJuego.adivina.withValues(alpha: 0.16),
              child: Icon(icono, color: ColorJuego.adivina, size: 20)),
          const SizedBox(width: Esp.m),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(p.titulo, maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloTituloFila),
              const SizedBox(height: 3),
              Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                ChipDificultad(dificultad: p.dificultad),
                Text(estado, style: estiloSecundario),
              ]),
            ]),
          ),
          if (p.termine) Icon(Icons.chevron_right_rounded, color: C.texto3),
        ]);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: alJugar,
        child: p.termine
            ? fila
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                fila,
                Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                  if (alRechazar != null) TextButton(onPressed: alRechazar, child: const Text('Rechazar')),
                  const SizedBox(width: Esp.xs),
                  FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: ColorJuego.adivina, foregroundColor: ColorJuego.adivinaFondo),
                    onPressed: alJugar,
                    child: const Text('Jugar'),
                  ),
                ]),
              ]),
      ),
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
            ? CircleAvatar(radius: 17, backgroundColor: C.superficie3, child: Icon(Icons.headphones_rounded, size: 18, color: C.texto2))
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

  /// Si en este tiempo el fragmento no empezó a sonar, se ofrece otra canción o elegir sin oír.
  static const avisoLento = Duration(seconds: 6);

  /// Y en este, las opciones salen solas (la partida nunca se queda en «Escuchando»).
  static const sinEsperarMas = Duration(seconds: 12);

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

  /// Por qué no se oyó (null = sonó o aún no se sabe).
  String? _sinSonido;

  /// El fragmento tarda en sonar: se ofrecen salidas.
  bool _lento = false;
  bool _cambiando = false;
  bool _respondiendo = false;
  bool _pedidas = false;
  bool _sono = false;
  final _marcador = MarcadorAdivina();
  FragmentoJuego? _frag;
  Timer? _guardiaLento, _guardiaFin, _avance;
  late final AnimationController _reloj = AnimationController(vsync: this, duration: ReglasAdivina.limite)
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed && _fase == _Fase.eligiendo) unawaited(_responder(null));
    });
  int _turno = 0;

  /// La siguiente pregunta, pedida mientras se ve el resultado de la anterior.
  Future<TurnoAdivina?>? _proxima;

  /// Tras responder, pasa solo a la siguiente canción en este tiempo (el botón adelanta).
  static const pausaResultado = Duration(milliseconds: 1600);

  DificultadAdivina get _dificultad => widget.partida.dificultad;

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
    _quitarGuardias();
    _avance?.cancel();
    _reloj.dispose();
    _frag?.parar();
    super.dispose();
  }

  void _quitarGuardias() {
    _guardiaLento?.cancel();
    _guardiaFin?.cancel();
    _guardiaLento = _guardiaFin = null;
  }

  Future<void> _siguiente() async {
    final turno = ++_turno;
    _quitarGuardias();
    setState(() {
      _fase = _Fase.cargando;
      _opciones = null;
      _resultado = null;
      _sinSonido = null;
      _lento = false;
      _pedidas = false;
    });
    try {
      final pedida = _proxima;
      _proxima = null;
      final t = await (pedida ?? widget.api.pregunta(widget.partida.id));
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
      _empezarPregunta(t.pregunta!, turno);
    } catch (e) {
      if (mounted && turno == _turno) {
        setState(() {
          _error = mensajeErrorJuego(e);
          _fase = _Fase.error;
        });
      }
    }
  }

  /// Suena la pregunta con sus guardianes: a los 6 s sin sonar se ofrece otra canción o elegir sin
  /// oír; a los 12 s las opciones salen solas.
  void _empezarPregunta(PreguntaAdivina q, int turno) {
    _quitarGuardias();
    setState(() {
      _pregunta = q;
      _fase = _Fase.escuchando;
      _opciones = null;
      _lento = false;
      _sono = false;
      _pedidas = false;
      _sinSonido = null;
    });
    _guardiaLento = Timer(AdivinaJuegoPagina.avisoLento, () {
      if (mounted && turno == _turno && _fase == _Fase.escuchando && !_sono) setState(() => _lento = true);
    });
    _guardiaFin = Timer(AdivinaJuegoPagina.sinEsperarMas, () {
      if (mounted && turno == _turno && _fase == _Fase.escuchando && !_sono && !_cambiando) {
        setState(() => _sinSonido ??= 'Esta canción tarda en sonar. Elige igual o vuelve a oírla.');
        unawaited(_pedirOpciones(turno));
      }
    });
    unawaited(_sonar(turno));
  }

  /// Suena el fragmento; en cuanto se oye, se piden las opciones (desde ahí corre el tiempo).
  Future<void> _sonar(int turno) async {
    final q = _pregunta;
    if (q == null) return;
    final f = _frag;
    if (f == null) {
      await _pedirOpciones(turno);
      return;
    }
    final ok = await f.sonar(q.pista.comoPista(), q.inicio, q.fragmento, alEmpezar: () {
      if (turno != _turno) return;
      _sono = true;
      _guardiaLento?.cancel();
      if (mounted && _lento) setState(() => _lento = false);
      unawaited(_pedirOpciones(turno));
    });
    if (!mounted || turno != _turno || _pedidas || ok) {
      if (mounted && turno == _turno && ok) await _pedirOpciones(turno);
      return;
    }
    // no sonó: si la base deja, se cambia por otra (no cuenta); si no, se elige igual
    final motivo = f is FragmentoAparte ? f.ultimoFallo : null;
    if (q.puedeCambiar && motivo != FalloFragmento.sinRed && await _cambiar(turno, solo: true)) return;
    if (!mounted || turno != _turno) return;
    setState(() => _sinSonido = switch (motivo) {
          FalloFragmento.sinRed => 'Sin internet no se pudo oír. Elige igual o vuelve a intentarlo.',
          FalloFragmento.bloqueo => 'YouTube no dejó oír esta canción. Elige igual o vuelve a intentarlo.',
          _ => 'No se pudo oír esta canción. Elige igual o vuelve a intentarlo.',
        });
    await _pedirOpciones(turno);
  }

  /// Cambia la pregunta por otra (antes de ver las opciones; no cuenta como fallo). Devuelve si se pudo.
  Future<bool> _cambiar(int turno, {bool solo = false}) async {
    final q = _pregunta;
    if (q == null || _cambiando || _pedidas || !q.puedeCambiar) return false;
    _cambiando = true;
    final f = _frag;
    if (f is FragmentoAparte) f.cancelar();
    if (mounted) setState(() {});
    try {
      final t = await widget.api.cambiarPregunta(widget.partida.id, q.n);
      if (!mounted || turno != _turno) return true;
      final nueva = t?.pregunta;
      if (nueva == null) return false;
      avisoJuego(context, solo ? 'Esa canción no se pudo oír. Va otra; no cuenta.' : 'Va otra canción; no cuenta.');
      _cambiando = false;
      // otro turno: lo que quedaba de la canción anterior (su sonido, sus guardianes) ya no cuenta
      _empezarPregunta(nueva, ++_turno);
      return true;
    } catch (e) {
      if (mounted && !solo) avisoJuego(context, mensajeErrorJuego(e));
      return false;
    } finally {
      _cambiando = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _pedirOpciones(int turno) async {
    final q = _pregunta;
    if (q == null || _pedidas || turno != _turno) return;
    _pedidas = true;
    _quitarGuardias();
    try {
      final o = await widget.api.opciones(widget.partida.id, q.n);
      if (!mounted || turno != _turno || o == null) return;
      setState(() {
        _opciones = o;
        _lento = false;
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
    setState(() => _sinSonido = null);
    final ok = await f.sonar(q.pista.comoPista(), q.inicio, q.fragmento);
    if (!ok && mounted && _pregunta == q && _fase == _Fase.eligiendo) {
      setState(() => _sinSonido = 'Tampoco se pudo oír esta vez. Elige igual.');
    }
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
      _adelantarSiguiente(r);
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

  /// Mientras se ve si acertaste: se pide ya la siguiente pregunta, se busca su sonido y, pasado
  /// [pausaResultado], se pasa sola (si no se tocó «Siguiente canción» antes).
  void _adelantarSiguiente(ResultadoRespuesta r) {
    final turno = _turno;
    if (!r.fin) {
      final f = widget.api.pregunta(widget.partida.id);
      f.catchError((Object _) => null).ignore();
      _proxima = f;
      final frag = _frag;
      if (frag is FragmentoAparte) {
        f.then((t) {
          final q = t?.pregunta;
          if (q != null) frag.precargar(q.pista.comoPista());
        }).catchError((Object _) {});
      }
    }
    _avance?.cancel();
    _avance = Timer(pausaResultado, () {
      if (mounted && turno == _turno && _fase == _Fase.revelado) unawaited(_siguiente());
    });
  }

  @override
  Widget build(BuildContext context) {
    final q = _pregunta;
    final fin = _fase == _Fase.fin;
    return Scaffold(
      backgroundColor: ColorJuego.adivinaFondo,
      appBar: AppBar(
        backgroundColor: ColorJuego.adivinaFondo,
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        titleSpacing: 0,
        title: Text(fin ? 'Resultado' : widget.partida.titulo, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Colors.white)),
        actions: [
          if (!fin)
            Padding(
              padding: const EdgeInsets.only(right: Esp.lado),
              child: Center(
                child: AnimatedSwitcher(
                  duration: Mov.normal,
                  transitionBuilder: (h, a) => FadeTransition(opacity: a, child: h),
                  child: Text('${_marcador.puntos} pts', key: ValueKey(_marcador.puntos),
                      style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: Colors.white,
                          fontFeatures: [FontFeature.tabularFigures()])),
                ),
              ),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: AnimatedSwitcher(
          duration: Mov.normal,
          switchInCurve: Mov.curva,
          child: KeyedSubtree(
            key: ValueKey(switch (_fase) {
              _Fase.cargando when q == null => 'cargando',
              _Fase.error => 'error',
              _Fase.fin => 'fin',
              _ => 'pregunta',
            }),
            child: switch (_fase) {
              _Fase.cargando when q == null => const Center(child: CircularProgressIndicator(color: ColorJuego.adivina)),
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
            const Icon(Icons.cloud_off_rounded, size: 44, color: Color(0xFFE3B3C9)),
            const SizedBox(height: Esp.m),
            Text(_error, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, height: 1.35)),
            const SizedBox(height: Esp.l),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: ColorJuego.adivina, foregroundColor: ColorJuego.adivinaFondo),
              onPressed: _siguiente,
              child: const Text('Seguir'),
            ),
          ]),
        ),
      );

  String _textoEstado(PreguntaAdivina q, ResultadoRespuesta? r) => switch (_fase) {
        _Fase.cargando => 'Va la siguiente…',
        _Fase.escuchando => _cambiando ? 'Buscando otra canción…' : 'Escucha…',
        _Fase.eligiendo => _frag == null
            ? 'Aquí no podemos sonar el fragmento sin delatar la canción. Juega desde la app de Caudal.'
            : _sinSonido ?? '¿Cuál suena?',
        _ => r == null ? '' : r.correcta ? '¡Acertaste! +${r.puntos}' : (r.elegida == null ? 'Se acabó el tiempo' : 'Era otra'),
      };

  Widget _vistaPregunta() {
    final q = _pregunta!;
    final o = _opciones;
    final r = _resultado;
    final estado = _textoEstado(q, r);
    final colorEstado = r == null ? Colors.white : (r.correcta ? const Color(0xFF7CF0B0) : const Color(0xFFFF9EA6));
    final largo = _fase == _Fase.eligiendo && _sinSonido != null;
    return ListView(padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.xs, Esp.lado, Esp.xl), children: [
      _Progreso(n: q.n, total: q.total, respondida: r != null),
      const SizedBox(height: Esp.m),
      Row(children: [
        ChipDificultad(dificultad: _dificultad, sobreColor: true),
        const SizedBox(width: Esp.s),
        Expanded(
          child: Text('Canción ${q.n} de ${q.total}${_marcador.racha >= 2 ? ' · racha de ${_marcador.racha}' : ''}',
              maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, color: Color(0xFFE3B3C9), fontWeight: FontWeight.w600)),
        ),
      ]),
      const SizedBox(height: Esp.xl),
      Center(
        child: _Disco(
          reloj: _reloj,
          fase: _fase,
          resultado: r,
          lado: (MediaQuery.sizeOf(context).height * 0.24).clamp(150.0, 210.0),
        ),
      ),
      const SizedBox(height: Esp.l),
      AnimatedSwitcher(
        duration: Mov.normal,
        child: Text(estado, key: ValueKey(estado), textAlign: TextAlign.center,
            style: TextStyle(fontSize: largo ? 15 : 21, fontWeight: largo ? FontWeight.w700 : FontWeight.w900,
                color: colorEstado, height: 1.25, letterSpacing: largo ? 0 : -0.3)),
      ),
      const SizedBox(height: 4),
      AnimatedOpacity(
        duration: Mov.normal,
        opacity: _fase == _Fase.escuchando ? 1 : 0,
        child: Text(q.queSuena, textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 13, color: Color(0xFFE3B3C9))),
      ),
      AnimatedSize(
        duration: Mov.normal,
        curve: Mov.curva,
        child: _lento && _fase == _Fase.escuchando ? _avisoLento(q) : const SizedBox(width: double.infinity),
      ),
      const SizedBox(height: Esp.l),
      for (var i = 0; i < 4; i++)
        Padding(
          padding: const EdgeInsets.only(bottom: Esp.s),
          child: o != null && i < o.opciones.length
              ? _BotonOpcion(
                  key: ValueKey('op-${q.n}-$i'),
                  orden: i,
                  opcion: o.opciones[i],
                  estado: r == null
                      ? _EstadoOpcion.libre
                      : i == r.correctaIdx
                          ? _EstadoOpcion.correcta
                          : i == r.elegida
                              ? _EstadoOpcion.mala
                              : _EstadoOpcion.apagada,
                  alTocar: _fase == _Fase.eligiendo ? () => _responder(i) : null,
                )
              : const _OpcionVacia(),
        ),
      const SizedBox(height: Esp.xs),
      if (_fase == _Fase.eligiendo)
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          TextButton.icon(
            style: TextButton.styleFrom(foregroundColor: Colors.white),
            onPressed: _frag == null ? null : _otraVez,
            icon: const Icon(Icons.replay_rounded),
            label: const Text('Volver a oír'),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: const Color(0xFFE3B3C9)),
            onPressed: () => _responder(null),
            child: const Text('No sé'),
          ),
        ]),
      if (_fase == _Fase.revelado && r != null) ...[
        const SizedBox(height: Esp.xs),
        _BarraSiguiente(key: ValueKey('sig-${q.n}'), duracion: pausaResultado),
        const SizedBox(height: Esp.s),
        SizedBox(
          height: 52,
          child: FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: ColorJuego.adivinaFondo,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
            onPressed: _siguiente,
            child: Text(r.fin ? 'Ver resultado' : 'Siguiente canción'),
          ),
        ),
      ],
    ]);
  }

  Widget _avisoLento(PreguntaAdivina q) => Padding(
        padding: const EdgeInsets.only(top: Esp.m),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 8),
          decoration: BoxDecoration(color: ColorJuego.adivinaPanel, borderRadius: BorderRadius.circular(16)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Tarda en sonar…', style: TextStyle(fontWeight: FontWeight.w800, color: Colors.white)),
            const SizedBox(height: 2),
            Text(q.puedeCambiar
                    ? 'Puedes pasar a otra canción (no cuenta) o elegir sin oírla.'
                    : 'Puedes elegir sin oírla; el tiempo empieza al ver las opciones.',
                style: const TextStyle(fontSize: 13, color: Color(0xFFE3B3C9), height: 1.3)),
            Wrap(alignment: WrapAlignment.end, children: [
              if (q.puedeCambiar)
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: Colors.white),
                  onPressed: _cambiando ? null : () => _cambiar(_turno),
                  child: const Text('Otra canción'),
                ),
              TextButton(
                style: TextButton.styleFrom(foregroundColor: ColorJuego.adivina),
                onPressed: _cambiando
                    ? null
                    : () {
                        final f = _frag;
                        if (f is FragmentoAparte) f.cancelar();
                        setState(() => _sinSonido = 'Elige sin oírla. Si quieres, «Volver a oír».');
                        unawaited(_pedirOpciones(_turno));
                      },
                child: const Text('Elegir sin oír'),
              ),
            ]),
          ]),
        ),
      );
}

/// Una rayita por pregunta: las hechas llenas, la de ahora a medias.
class _Progreso extends StatelessWidget {
  const _Progreso({required this.n, required this.total, required this.respondida});
  final int n, total;
  final bool respondida;

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Canción $n de $total',
        excludeSemantics: true,
        child: Row(children: [
          for (var i = 1; i <= total; i++)
            Expanded(
              child: AnimatedContainer(
                duration: Mov.normal,
                height: 4,
                margin: const EdgeInsets.symmetric(horizontal: 2),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(2),
                  color: i < n || (i == n && respondida)
                      ? ColorJuego.adivina
                      : i == n
                          ? Colors.white.withValues(alpha: 0.6)
                          : Colors.white.withValues(alpha: 0.14),
                ),
              ),
            ),
        ]),
      );
}

/// El disco del centro: mientras suena, barras que bailan; al elegir, la cuenta atrás grande con su aro;
/// al responder, la carátula de la canción con un sello de acierto o fallo.
class _Disco extends StatelessWidget {
  const _Disco({required this.reloj, required this.fase, required this.resultado, required this.lado});
  final Animation<double> reloj;
  final _Fase fase;
  final ResultadoRespuesta? resultado;
  final double lado;

  @override
  Widget build(BuildContext context) {
    final r = resultado;
    final escuchando = fase == _Fase.escuchando || fase == _Fase.cargando;
    final Widget centro;
    if (r != null) {
      final ok = r.correcta;
      centro = Stack(key: const ValueKey('respuesta'), alignment: Alignment.center, children: [
        if (r.cancion != null)
          Portada(url: r.cancion!.miniatura, lado: lado - 26, circulo: true)
        else
          SizedBox(width: lado - 26, height: lado - 26),
        Positioned(
          right: lado * 0.06,
          bottom: lado * 0.06,
          child: Container(
            width: lado * 0.26,
            height: lado * 0.26,
            decoration: BoxDecoration(
              color: ok ? C.exito : C.error,
              shape: BoxShape.circle,
              border: Border.all(color: ColorJuego.adivinaFondo, width: 4),
            ),
            child: Icon(ok ? Icons.check_rounded : Icons.close_rounded, color: Colors.white, size: lado * 0.15),
          ),
        ),
      ]);
    } else if (escuchando) {
      centro = BarrasOido(key: const ValueKey('oido'), alto: lado * 0.3, barras: 5, color: Colors.white, activo: fase == _Fase.escuchando);
    } else {
      centro = AnimatedBuilder(
        key: const ValueKey('cuenta'),
        animation: reloj,
        builder: (_, _) {
          final quedan = ((1 - reloj.value) * ReglasAdivina.limite.inSeconds).ceil();
          return Semantics(
            liveRegion: true,
            label: 'Quedan $quedan segundos',
            excludeSemantics: true,
            child: Text('$quedan',
                style: TextStyle(fontSize: lado * 0.3, fontWeight: FontWeight.w900, height: 1, color: Colors.white,
                    fontFeatures: const [FontFeature.tabularFigures()])),
          );
        },
      );
    }
    return SizedBox(
      width: lado,
      height: lado,
      child: Stack(alignment: Alignment.center, children: [
        Container(
          width: lado,
          height: lado,
          decoration: const BoxDecoration(color: ColorJuego.adivinaPanel, shape: BoxShape.circle),
        ),
        if (r == null && !escuchando)
          AnimatedBuilder(
            animation: reloj,
            builder: (_, _) => SizedBox(
              width: lado - 10,
              height: lado - 10,
              child: CircularProgressIndicator(
                value: 1 - reloj.value,
                strokeWidth: 6,
                strokeCap: StrokeCap.round,
                color: Color.lerp(ColorJuego.adivina, const Color(0xFFFF8A5B), reloj.value)!,
                backgroundColor: Colors.white.withValues(alpha: 0.1),
              ),
            ),
          ),
        if (r != null)
          Container(
            width: lado - 6,
            height: lado - 6,
            decoration: BoxDecoration(shape: BoxShape.circle,
                border: Border.all(color: r.correcta ? C.exito : C.error, width: 3)),
          ),
        AnimatedSwitcher(
          duration: Mov.normal,
          switchInCurve: Mov.curva,
          transitionBuilder: (h, a) => FadeTransition(
            opacity: a,
            child: ScaleTransition(scale: Tween(begin: 0.92, end: 1.0).animate(a), child: h),
          ),
          child: centro,
        ),
      ]),
    );
  }
}

/// La barrita que se llena mientras llega sola la siguiente canción.
class _BarraSiguiente extends StatelessWidget {
  const _BarraSiguiente({super.key, required this.duracion});
  final Duration duracion;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: duracion,
        builder: (_, v, _) => ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: LinearProgressIndicator(
            value: v,
            minHeight: 3,
            color: Colors.white.withValues(alpha: 0.7),
            backgroundColor: Colors.white.withValues(alpha: 0.1),
          ),
        ),
      );
}

enum _EstadoOpcion { libre, correcta, mala, apagada }

/// El hueco de una opción mientras suena el fragmento (así nada salta al aparecer).
class _OpcionVacia extends StatelessWidget {
  const _OpcionVacia();
  @override
  Widget build(BuildContext context) => Container(
        height: 64,
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.04), borderRadius: BorderRadius.circular(18)),
      );
}

class _BotonOpcion extends StatelessWidget {
  const _BotonOpcion({super.key, required this.orden, required this.opcion, required this.estado, this.alTocar});
  final int orden;
  final OpcionAdivina opcion;
  final _EstadoOpcion estado;
  final VoidCallback? alTocar;

  @override
  Widget build(BuildContext context) {
    final (fondo, tinta, tinta2) = switch (estado) {
      _EstadoOpcion.correcta => (C.exito, const Color(0xFF052414), const Color(0xFF0E4A2A)),
      _EstadoOpcion.mala => (C.error, Colors.white, const Color(0xFFFFE3E5)),
      _EstadoOpcion.apagada => (ColorJuego.adivinaPanel, Colors.white, const Color(0xFFE3B3C9)),
      _EstadoOpcion.libre => (ColorJuego.adivinaPanel, Colors.white, const Color(0xFFE3B3C9)),
    };
    // las cuatro entran escalonadas (40 ms cada una); con «menos movimiento», sin animar
    final quieto = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final boton = AnimatedOpacity(
      duration: Mov.normal,
      opacity: estado == _EstadoOpcion.apagada ? 0.45 : 1,
      child: AnimatedContainer(
        duration: Mov.normal,
        curve: Mov.curva,
        decoration: BoxDecoration(color: fondo, borderRadius: BorderRadius.circular(18)),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: alTocar,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 64),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                      Text(opcion.titulo, maxLines: 2, overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: tinta, height: 1.2)),
                      if (opcion.artista.isNotEmpty)
                        Text(opcion.artista, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13, color: tinta2, height: 1.3)),
                    ]),
                  ),
                  if (estado == _EstadoOpcion.correcta || estado == _EstadoOpcion.mala)
                    Icon(estado == _EstadoOpcion.correcta ? Icons.check_rounded : Icons.close_rounded, color: tinta),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
    if (quieto) return boton;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Mov.normal + Duration(milliseconds: 40 * orden),
      curve: Interval(orden * 0.12, 1, curve: Mov.curva),
      builder: (_, v, hijo) => Opacity(opacity: v, child: Transform.translate(offset: Offset(0, 10 * (1 - v)), child: hijo)),
      child: boton,
    );
  }
}

class _VistaFinal extends StatelessWidget {
  const _VistaFinal({required this.partida, required this.marcador});
  final PartidaAdivina partida;
  final MarcadorAdivina marcador;

  static const _suave = Color(0xFFE3B3C9);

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
      Center(child: ChipDificultad(dificultad: p.dificultad, sobreColor: true)),
      const SizedBox(height: Esp.m),
      Text(titular, textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: -0.4)),
      const SizedBox(height: Esp.l),
      TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: puntos.toDouble()),
        duration: MediaQuery.maybeDisableAnimationsOf(context) ?? false ? Duration.zero : const Duration(milliseconds: 700),
        curve: Curves.easeOutQuart,
        builder: (_, v, _) => Text('${v.round()}', textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 64, fontWeight: FontWeight.w900, color: ColorJuego.adivina, height: 1,
                fontFeatures: [FontFeature.tabularFigures()])),
      ),
      const Text('puntos', textAlign: TextAlign.center, style: TextStyle(color: _suave)),
      const SizedBox(height: Esp.m),
      Text('$aciertos de ${p.total} canciones', textAlign: TextAlign.center,
          style: const TextStyle(fontWeight: FontWeight.w800, color: Colors.white)),
      if (p.dificultad != DificultadAdivina.normal)
        Text('Puntos ${p.dificultad.puntosTexto.replaceFirst(' puntos', '')} por jugar en ${p.dificultad.texto.toLowerCase()}',
            textAlign: TextAlign.center, style: const TextStyle(fontSize: 12.5, color: _suave)),
      if (p.modo == ModoAdivina.duelo && !p.resuelto && p.termine) ...[
        const SizedBox(height: Esp.l),
        Text('Esperando a ${p.creador.yo ? (p.rival?.visible ?? 'tu rival') : p.creador.visible}. '
            'Cuando juegue, aquí verás quién ganó.', style: const TextStyle(color: _suave), textAlign: TextAlign.center),
      ],
      if (p.jugadores.length > 1) ...[
        const SizedBox(height: Esp.xl),
        const Text('Resultados', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: Colors.white)),
        const SizedBox(height: Esp.s),
        for (final (i, j) in p.jugadores.indexed)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: AvatarPerfil(nombre: j.persona.visible, fotoUrl: j.persona.fotoUrl ?? '', radio: 18),
            title: Text('${i + 1}. ${j.persona.visible}${j.yo ? ' (tú)' : ''}', maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white)),
            subtitle: Text(j.rechazado
                ? 'Rechazó el duelo'
                : j.terminado
                    ? '${j.aciertos} aciertos · ${(j.msTotal / 1000).toStringAsFixed(1)} s en total'
                    : 'Va por la ${j.respondidas} de ${p.total}', style: const TextStyle(color: _suave, fontSize: 13)),
            trailing: Text('${j.puntos}', style: const TextStyle(fontWeight: FontWeight.w900, color: Colors.white)),
          ),
      ],
      if (p.respuestas.isNotEmpty) ...[
        const SizedBox(height: Esp.xl),
        const Text('Las canciones', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: Colors.white)),
        const SizedBox(height: Esp.s),
        for (final r in p.respuestas)
          if (r.cancion != null)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Portada(url: r.cancion!.miniatura, lado: 44, radio: 10),
              title: Text(r.cancion!.titulo, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white)),
              subtitle: Text(r.cancion!.artista, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: _suave, fontSize: 13)),
              trailing: r.correcta
                  ? Text('+${r.puntos}', style: const TextStyle(color: Color(0xFF7CF0B0), fontWeight: FontWeight.w900))
                  : const Icon(Icons.close_rounded, color: Color(0xFFFF9EA6)),
              onTap: () {
                try {
                  Caudal.leer(context).reproducirPista(context, r.cancion!.comoPista());
                } catch (_) {}
              },
            ),
      ],
      const SizedBox(height: Esp.xl),
      SizedBox(
        height: 52,
        child: FilledButton(
          style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: ColorJuego.adivinaFondo,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
          onPressed: () => Navigator.of(context).maybePop(),
          child: const Text('Volver al salón'),
        ),
      ),
    ]);
  }
}
