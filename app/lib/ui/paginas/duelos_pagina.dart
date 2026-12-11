import 'package:flutter/material.dart';

import '../../nucleo/coleccion.dart' show Json;
import '../../nucleo/juegos_musicales.dart';
import '../comunes.dart' show Portada;
import '../premium/elegir_cancion.dart' show elegirCancion;
import '../servicios.dart';
import '../tema.dart';
import 'jugar_pagina.dart';

/// «Duelos de canciones»: el torneo semanal de 8 canciones. Escuchas un fragmento de cada una, votas
/// (un voto por duelo) y ves cómo va. Cuartos lunes y martes, semifinales miércoles y jueves, final de
/// viernes a domingo. Abajo: el cuadro, la campeona y tu propuesta para la semana que viene.

class DuelosPagina extends StatefulWidget {
  const DuelosPagina({super.key, this.api, this.fragmento, this.elegir});

  /// Para las pruebas (en la app: la sesión de la cuenta, el reproductor y el buscador de canciones).
  final JuegosApi? api;
  final FragmentoJuego? fragmento;
  final Future<Json?> Function(BuildContext context)? elegir;

  @override
  State<DuelosPagina> createState() => _DuelosPaginaState();
}

class _DuelosPaginaState extends State<DuelosPagina> {
  JuegosApi? _api;
  FragmentoJuego? _frag;
  bool _listo = false;
  SemanaDuelos? _s;
  List<CampeonaPasada> _campeonas = const [];
  bool _cargando = true;
  String? _error;
  final Set<int> _votando = {};

  /// Qué suena: (cruce, lado).
  (int, int)? _sonando;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_listo) return;
    _listo = true;
    _api = widget.api ?? juegosApiDe(context);
    // motor aparte (no entra al historial ni a los retos); en la web, el reproductor principal
    _frag = widget.fragmento ?? FragmentoAparte.de(context) ?? FragmentoReproductor.de(context);
    Future.microtask(_cargar);
  }

  @override
  void dispose() {
    _frag?.parar();
    super.dispose();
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
      final s = await api.duelos();
      List<CampeonaPasada> c = const [];
      try {
        c = await api.campeonas();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _s = s;
        _campeonas = c;
      });
    } catch (e) {
      if (mounted) setState(() => _error = mensajeErrorJuego(e));
    }
    if (mounted) setState(() => _cargando = false);
  }

  Future<void> _escuchar(CruceDuelo c, int lado) async {
    final cancion = _s?.cancion(lado == 0 ? c.a : c.b);
    final f = _frag;
    if (cancion == null || f == null) return;
    if (_sonando == (c.id, lado)) {
      f.parar();
      setState(() => _sonando = null);
      return;
    }
    setState(() => _sonando = (c.id, lado));
    await f.sonar(cancion.comoPista(), cancion.inicioFragmento, const Duration(seconds: 15));
    if (mounted && _sonando == (c.id, lado)) setState(() => _sonando = null);
  }

  Future<void> _votar(CruceDuelo c, int lado) async {
    final api = _api;
    if (api == null || _votando.contains(c.id)) return;
    setState(() => _votando.add(c.id));
    try {
      final s = await api.votarDuelo(c.id, lado);
      if (mounted && s != null) setState(() => _s = s);
    } catch (e) {
      if (mounted) avisoJuego(context, mensajeErrorJuego(e));
    }
    if (mounted) setState(() => _votando.remove(c.id));
  }

  Future<void> _proponer() async {
    final api = _api;
    if (api == null) return;
    Json? pista;
    try {
      pista = widget.elegir != null
          ? await widget.elegir!(context)
          : await elegirCancion(context, titulo: 'Propón una canción para el próximo torneo');
    } catch (_) {}
    if (pista == null || !mounted) return;
    if ('${pista['video_id'] ?? ''}'.isEmpty) {
      avisoJuego(context, 'Elige una canción del buscador de Caudal (no un archivo de tu teléfono).');
      return;
    }
    try {
      final s = await api.proponer(pista);
      if (!mounted) return;
      if (s != null) setState(() => _s = s);
      avisoJuego(context, 'Propuesta enviada. Si gusta, entra al torneo del lunes.');
    } catch (e) {
      if (mounted) avisoJuego(context, mensajeErrorJuego(e));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: C.fondo,
        appBar: AppBar(title: const Text('Duelos de canciones'), backgroundColor: C.fondo),
        body: _cuerpo(),
      );

  Widget _cuerpo() {
    if (_api == null && !_cargando) {
      return const Center(child: Padding(padding: EdgeInsets.all(Esp.xl),
          child: Text('Entra con tu cuenta para votar en los duelos.', style: estiloSecundario)));
    }
    final s = _s;
    if (s == null) {
      if (_cargando) return const Center(child: CircularProgressIndicator());
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(Esp.xl),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(_error ?? 'No pudimos abrir los duelos.', textAlign: TextAlign.center, style: estiloSecundario),
            TextButton(onPressed: _cargar, child: const Text('Reintentar')),
          ]),
        ),
      );
    }
    final abiertos = s.abiertos;
    return RefreshIndicator(
      onRefresh: _cargar,
      child: ListView(padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.xs, Esp.lado, 48), children: [
        if (!s.existe) ...[
          const Text('El torneo aún no está listo', style: estiloTituloPagina),
          const SizedBox(height: Esp.s),
          const Text('Se arma solo con las canciones que propone la comunidad y las que más gustan en Caudal. '
              'Vuelve en un rato.', style: estiloSecundario),
        ] else ...[
          Text(s.ronda == null ? 'Torneo terminado' : nombreRonda(s.ronda!), style: estiloTituloPagina),
          const SizedBox(height: Esp.xs),
          Text(
              [
                'Semana del ${fechaCorta(s.semana)}',
                if (abiertos.isNotEmpty && abiertos.first.cierra != null) '${textoQueda(abiertos.first.cierra)} para votar',
              ].join(' · '),
              style: estiloSecundario),
          if (s.campeona != null) ...[
            const SizedBox(height: Esp.l),
            _Campeona(cancion: s.campeona!),
          ],
          for (final c in abiertos) ...[
            const SizedBox(height: Esp.l),
            _TarjetaDuelo(
              cruce: c,
              a: s.cancion(c.a),
              b: s.cancion(c.b),
              sonando: _sonando?.$1 == c.id ? _sonando!.$2 : null,
              votando: _votando.contains(c.id),
              alEscuchar: (lado) => _escuchar(c, lado),
              alVotar: (lado) => _votar(c, lado),
            ),
          ],
          const SizedBox(height: Esp.entreSecciones),
          const Text('El cuadro', style: estiloTituloSeccion),
          const SizedBox(height: Esp.m),
          _Cuadro(semana: s),
        ],
        const SizedBox(height: Esp.entreSecciones),
        const Text('Propón para la próxima semana', style: estiloTituloSeccion),
        const SizedBox(height: Esp.xs),
        Text(
            s.propuestas == 0
                ? 'Las canciones más propuestas entran al torneo del lunes. Una propuesta por cuenta.'
                : 'Ya hay ${s.propuestas == 1 ? '1 propuesta' : '${s.propuestas} propuestas'}. Las más repetidas entran al torneo del lunes.',
            style: estiloSecundario),
        const SizedBox(height: Esp.m),
        if (s.propuesta != null)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Portada(url: s.propuesta!.miniatura, lado: 44, radio: 8),
            title: Text(s.propuesta!.titulo, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: const Text('Tu propuesta', style: estiloSecundario),
            trailing: TextButton(onPressed: _proponer, child: const Text('Cambiar')),
          )
        else
          OutlinedButton.icon(
            onPressed: _proponer,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Proponer una canción'),
          ),
        if (_campeonas.isNotEmpty) ...[
          const SizedBox(height: Esp.entreSecciones),
          const Text('Campeonas anteriores', style: estiloTituloSeccion),
          const SizedBox(height: Esp.s),
          for (final c in _campeonas)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Portada(url: c.cancion.miniatura, lado: 44, radio: 8),
              title: Text(c.cancion.titulo, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text('${c.cancion.artista} · semana del ${fechaCorta(c.semana)}',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
              trailing: const Icon(Icons.emoji_events_rounded, color: Color(0xFFFFD34D)),
              onTap: () {
                try {
                  Caudal.leer(context).reproducirPista(context, c.cancion.comoPista());
                } catch (_) {}
              },
            ),
        ],
      ]),
    );
  }
}

/// Un duelo abierto: las dos canciones enfrentadas, cada una con su color, su fragmento y su voto.
class _TarjetaDuelo extends StatelessWidget {
  const _TarjetaDuelo({required this.cruce, required this.a, required this.b, required this.alEscuchar,
      required this.alVotar, this.sonando, this.votando = false});
  final CruceDuelo cruce;
  final CancionJuego? a, b;
  final int? sonando;
  final bool votando;
  final ValueChanged<int> alEscuchar, alVotar;

  @override
  Widget build(BuildContext context) {
    final c = cruce;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        color: C.superficie,
        border: Border.all(color: C.borde),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        _Lado(cancion: a, color: ColorJuego.duelosA, sonando: sonando == 0, votada: c.miVoto == 0,
            puedeVotar: c.miVoto == null && !votando, pct: c.pctA, alEscuchar: () => alEscuchar(0), alVotar: () => alVotar(0)),
        Stack(alignment: Alignment.center, children: [
          Divider(height: 1, color: C.borde),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(color: C.fondo, borderRadius: BorderRadius.circular(20), border: Border.all(color: C.borde)),
            child: const Text('VS', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, letterSpacing: 1.5)),
          ),
        ]),
        _Lado(cancion: b, color: ColorJuego.duelosB, sonando: sonando == 1, votada: c.miVoto == 1,
            puedeVotar: c.miVoto == null && !votando, pct: c.pctB, alEscuchar: () => alEscuchar(1), alVotar: () => alVotar(1)),
        if (c.conResultado)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
            child: Text(c.votos == 1 ? '1 voto' : '${c.votos ?? 0} votos', style: estiloDetalle),
          )
        else
          const Padding(
            padding: EdgeInsets.fromLTRB(14, 0, 14, 12),
            child: Text('Escucha las dos y vota: después verás cómo va.', style: estiloDetalle),
          ),
      ]),
    );
  }
}

class _Lado extends StatelessWidget {
  const _Lado({required this.cancion, required this.color, required this.sonando, required this.votada,
      required this.puedeVotar, required this.alEscuchar, required this.alVotar, this.pct});
  final CancionJuego? cancion;
  final Color color;
  final bool sonando, votada, puedeVotar;
  final int? pct;
  final VoidCallback alEscuchar, alVotar;

  @override
  Widget build(BuildContext context) {
    final c = cancion;
    final p = pct;
    return Stack(children: [
      // la barra del porcentaje, de fondo (crece al votar)
      Positioned.fill(
        child: Align(
          alignment: Alignment.centerLeft,
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: p == null ? 0 : p / 100),
            duration: Mov.entrada,
            curve: Mov.curvaEntrada,
            builder: (_, v, _) => FractionallySizedBox(
              widthFactor: v,
              heightFactor: 1,
              child: ColoredBox(color: color.withValues(alpha: votada ? 0.24 : 0.12)),
            ),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
        child: Row(children: [
          Stack(alignment: Alignment.center, children: [
            Portada(url: c?.miniatura ?? '', lado: 58, radio: 12),
            Material(
              color: Colors.black45,
              shape: const CircleBorder(),
              child: IconButton(
                tooltip: sonando ? 'Parar' : 'Escuchar un fragmento',
                visualDensity: VisualDensity.compact,
                onPressed: alEscuchar,
                icon: Icon(sonando ? Icons.stop_rounded : Icons.play_arrow_rounded, color: Colors.white),
              ),
            ),
          ]),
          const SizedBox(width: Esp.m),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(c?.titulo ?? 'Canción', maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, height: 1.2)),
              Text(c?.artista ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
              if (sonando) ...[
                const SizedBox(height: 4),
                BarrasOido(color: color, alto: 14, barras: 4),
              ],
            ]),
          ),
          const SizedBox(width: Esp.s),
          if (p != null)
            Text('$p %', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: color))
          else
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: color, foregroundColor: Colors.black,
                  visualDensity: VisualDensity.compact),
              onPressed: puedeVotar ? alVotar : null,
              child: const Text('Votar'),
            ),
          if (votada) Padding(padding: const EdgeInsets.only(left: 4), child: Icon(Icons.how_to_vote_rounded, color: color, size: 18)),
        ]),
      ),
    ]);
  }
}

class _Campeona extends StatelessWidget {
  const _Campeona({required this.cancion});
  final CancionJuego cancion;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(Esp.l),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          gradient: LinearGradient(colors: [ColorJuego.duelosA.withValues(alpha: 0.35), ColorJuego.duelosB.withValues(alpha: 0.25)]),
        ),
        child: Row(children: [
          Portada(url: cancion.miniatura, lado: 64, radio: 12),
          const SizedBox(width: Esp.l),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Row(children: [
                Icon(Icons.emoji_events_rounded, color: Color(0xFFFFD34D), size: 18),
                SizedBox(width: 4),
                Text('Campeona de la semana', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
              ]),
              const SizedBox(height: 4),
              Text(cancion.titulo, maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
              Text(cancion.artista, maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
            ]),
          ),
        ]),
      );
}

/// El cuadro del torneo en tres columnas (cuartos, semifinales, final), con la que pasó resaltada.
class _Cuadro extends StatelessWidget {
  const _Cuadro({required this.semana});
  final SemanaDuelos semana;

  @override
  Widget build(BuildContext context) {
    Widget columna(int ronda, int huecos) {
      final cruces = semana.deRonda(ronda);
      return Expanded(
        child: Column(children: [
          Text(nombreRonda(ronda), style: estiloDetalle, maxLines: 1, overflow: TextOverflow.ellipsis),
          const SizedBox(height: Esp.s),
          for (var i = 0; i < huecos; i++)
            Padding(
              padding: EdgeInsets.symmetric(vertical: ronda == 1 ? 4 : ronda == 2 ? 30 : 84),
              child: _CajaCruce(semana: semana, cruce: cruces.where((c) => c.pos == i).firstOrNull),
            ),
        ]),
      );
    }

    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      columna(1, 4),
      const SizedBox(width: 6),
      columna(2, 2),
      const SizedBox(width: 6),
      columna(3, 1),
    ]);
  }
}

class _CajaCruce extends StatelessWidget {
  const _CajaCruce({required this.semana, this.cruce});
  final SemanaDuelos semana;
  final CruceDuelo? cruce;

  @override
  Widget build(BuildContext context) {
    final c = cruce;
    Widget linea(int? i, Color color) {
      final cancion = i == null ? null : semana.cancion(i);
      final gano = c?.ganador != null && c!.ganador == i;
      final perdio = c?.ganador != null && c!.ganador != i;
      return Container(
        height: 26,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: gano ? color.withValues(alpha: 0.28) : C.superficie2,
          border: Border(left: BorderSide(color: color, width: 3)),
        ),
        alignment: Alignment.centerLeft,
        child: Text(cancion?.titulo ?? 'Por decidir', maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, fontWeight: gano ? FontWeight.w900 : FontWeight.w600,
                color: perdio || cancion == null ? C.texto3 : C.texto)),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Column(children: [
        linea(c?.a, ColorJuego.duelosA),
        const SizedBox(height: 1),
        linea(c?.b, ColorJuego.duelosB),
      ]),
    );
  }
}
