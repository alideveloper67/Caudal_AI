// La fila de notas de los amigos (como las notas de Instagram): la mía primero (o «+ Tu nota») y
// después las de mis amigos, cada una como burbuja sobre su foto. Va arriba en Inicio y en Mensajes › Chats.
// Con las historias musicales (historias_ui.dart), la foto lleva el aro de las que faltan por ver.
// En Inicio, además, el aviso de la semana: «Esta semana 3 personas vieron tu perfil…».

import 'package:flutter/material.dart';

import '../../nucleo/historias.dart';
import '../../nucleo/mi_foto.dart';
import '../../nucleo/perfil_social.dart';
import '../comunes.dart';
import '../servicios.dart';
import '../tema.dart';
import 'historias_ui.dart';
import 'perfil_comun.dart';
import 'perfil_pagina.dart';
import 'perfil_social_ui.dart';

/// La fila de burbujas. Con [notas] ya cargadas (pruebas) no pide nada. Con [historiasApi] (o
/// [historias] ya cargadas) suma las historias: aro de color en la foto de quien tiene alguna sin ver
/// (al tocar la foto se abren), las personas que solo tienen historias y el «+» en la mía.
class FilaNotas extends StatefulWidget {
  const FilaNotas({super.key, this.api, this.notas, this.miNombre = '', this.miFoto = '', this.mostrarVacia = false,
      this.relleno = const EdgeInsets.symmetric(horizontal: Esp.lado), this.historiasApi, this.historias});

  final PerfilSocialApi? api;
  final List<NotaMusical>? notas;
  final HistoriasApi? historiasApi;
  final List<GrupoHistorias>? historias;
  final String miNombre;
  final String miFoto;

  /// Sin notas de amigos: ¿se enseña igual (solo con mi «+ Tu nota»)?
  final bool mostrarVacia;
  final EdgeInsets relleno;

  @override
  State<FilaNotas> createState() => _FilaNotasState();
}

class _FilaNotasState extends State<FilaNotas> {
  late List<NotaMusical>? _notas = widget.notas;
  late List<GrupoHistorias> _grupos = widget.historias ?? const [];

  @override
  void initState() {
    super.initState();
    if (_notas == null) _cargar();
    if (widget.historias == null) _cargarHistorias();
  }

  @override
  void didUpdateWidget(FilaNotas old) {
    super.didUpdateWidget(old);
    if (widget.notas != null && !identical(widget.notas, old.notas)) _notas = widget.notas;
    if (widget.historias != null && !identical(widget.historias, old.historias)) _grupos = widget.historias!;
  }

  Future<void> _cargarHistorias() async {
    final api = widget.historiasApi;
    if (api == null) return;
    try {
      final g = await api.amigos();
      if (mounted) setState(() => _grupos = g);
    } catch (_) {}
  }

  GrupoHistorias? _grupoDe(String usuario) => _grupos.where((g) => g.usuario == usuario).firstOrNull;

  /// Abre las historias desde la persona [usuario] (y sigue con las demás de la fila).
  Future<void> _verHistorias(String usuario) async {
    final api = widget.historiasApi;
    final i = _grupos.indexWhere((g) => g.usuario == usuario);
    if (api == null || i < 0) return;
    final r = await verHistoriasDeFila(context, api, _grupos, i);
    if (!mounted) return;
    if (r != null) {
      // lo visto se marca al momento; luego se pregunta de nuevo (por si se borró o caducó algo)
      setState(() => _grupos = [for (final g in _grupos) r.where((x) => x.usuario == g.usuario).firstOrNull ?? g]);
    }
    _cargarHistorias();
  }

  Future<void> _crearHistoria() async {
    final api = widget.historiasApi;
    if (api == null) return;
    final h = await crearHistoria(context, api);
    if (h != null && mounted) _cargarHistorias();
  }

  Future<void> _cargar() async {
    final api = widget.api;
    if (api == null) return;
    try {
      final n = await api.notasAmigos();
      if (mounted) setState(() => _notas = n);
    } catch (_) {}
  }

  Future<void> _publicar() async {
    final api = widget.api;
    if (api == null) return;
    final n = await publicarNota(context, api);
    if (n != null && mounted) {
      Caudal.leer(context).avisar('Tu nota ya está arriba de tu foto durante 24 horas.');
      _cargar();
    }
  }

  void _ver(NotaMusical n) {
    final api = widget.api;
    if (api == null) return;
    final autor = n.autor;
    verNota(context, api, n,
        usuario: autor?.usuario ?? '',
        nombre: autor?.visible ?? '',
        puedeReaccionar: !n.esMia,
        alCambiar: (_) => _cargar());
  }

  @override
  Widget build(BuildContext context) {
    final notas = _notas;
    final conHistorias = widget.historiasApi != null || widget.historias != null;
    if (notas == null && _grupos.isEmpty) return const SizedBox.shrink();
    final lista = notas ?? const <NotaMusical>[];
    final mia = lista.where((n) => n.esMia).firstOrNull;
    final ajenas = lista.where((n) => !n.esMia).toList();
    final miGrupo = _grupos.where((g) => g.esMio).firstOrNull;
    // quien tiene historias pero no nota: las que faltan por ver van antes que las notas
    final conNota = {for (final n in ajenas) n.autor?.usuario};
    final soloHistorias = _grupos.where((g) => !g.esMio && !conNota.contains(g.usuario)).toList();
    final nuevas = soloHistorias.where((g) => g.haySinVer).toList();
    final vistas = soloHistorias.where((g) => !g.haySinVer).toList();
    if (ajenas.isEmpty && soloHistorias.isEmpty && !widget.mostrarVacia) return const SizedBox.shrink();
    Widget soloHistoria(GrupoHistorias g) => _Persona(
          nombre: g.persona.visible,
          foto: g.persona.fotoUrl,
          iniciales: g.persona.visible,
          marco: g.persona.marco,
          historias: g,
          conHistorias: true,
          alPulsar: () => _verHistorias(g.usuario),
          alAbrirPerfil: () => abrirPerfil(context, g.usuario),
        );
    final otras = <Widget>[
      for (final g in nuevas) soloHistoria(g),
      for (final n in ajenas)
        _Persona(
          nombre: n.autor?.visible ?? '',
          foto: n.autor?.fotoUrl ?? '',
          iniciales: n.autor?.visible ?? '',
          marco: n.autor?.marco ?? 'ninguno',
          nota: n,
          historias: _grupoDe(n.autor?.usuario ?? ''),
          conHistorias: conHistorias,
          alPulsar: () => _ver(n),
          alVerHistorias: _grupoDe(n.autor?.usuario ?? '') == null ? null : () => _verHistorias(n.autor!.usuario),
          alAbrirPerfil: n.autor == null ? null : () => abrirPerfil(context, n.autor!.usuario),
        ),
      for (final g in vistas) soloHistoria(g),
    ];
    return SizedBox(
      height: conHistorias ? 182 : 170,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: widget.relleno,
        children: [
          _Persona(
            nombre: 'Tu nota',
            // mi foto (también GIF): la de «Editar perfil» guardada en el teléfono; sin ella, la del servidor
            foto: [widget.miFoto, MiFoto.valor.value.$1, mia?.autor?.fotoUrl, miGrupo?.persona.fotoUrl].firstWhere((f) => f != null && f.isNotEmpty, orElse: () => '')!,
            iniciales: widget.miNombre,
            nota: mia,
            invitar: mia == null,
            historias: miGrupo,
            conHistorias: conHistorias,
            alPulsar: mia == null ? _publicar : () => _ver(mia),
            alVerHistorias: miGrupo == null ? null : () => _verHistorias(miGrupo.usuario),
            alCrearHistoria: widget.historiasApi == null ? null : _crearHistoria,
          ),
          for (final (i, w) in otras.indexed) Entrada(indice: i, child: w),
        ],
      ),
    );
  }
}

class _Persona extends StatelessWidget {
  const _Persona({
    required this.nombre,
    required this.foto,
    required this.iniciales,
    required this.alPulsar,
    this.nota,
    this.invitar = false,
    this.marco = 'ninguno',
    this.alAbrirPerfil,
    this.historias,
    this.conHistorias = false,
    this.alVerHistorias,
    this.alCrearHistoria,
  });

  final String nombre;
  final String foto;
  final String iniciales;
  final NotaMusical? nota;
  final bool invitar;
  final String marco;
  final VoidCallback alPulsar;
  final VoidCallback? alAbrirPerfil;

  /// Sus historias (null si no tiene): aro de color si hay alguna sin ver; tocar la foto las abre.
  final GrupoHistorias? historias;

  /// ¿La fila enseña historias? (deja sitio para el aro aunque esta persona no tenga)
  final bool conHistorias;
  final VoidCallback? alVerHistorias;

  /// Solo en la mía: el «+» para crear una historia.
  final VoidCallback? alCrearHistoria;

  @override
  Widget build(BuildContext context) {
    final g = historias;
    final hay = g != null && !g.vacio;
    final avatar = AroHistorias(
      hay: hay,
      sinVer: g?.haySinVer ?? false,
      radio: 30,
      grosor: 2.6,
      child: AvatarPerfil(nombre: iniciales.isEmpty ? '?' : iniciales, fotoUrl: foto, radio: 30, marco: marco),
    );
    return SizedBox(
      width: 96,
      child: Column(children: [
        SizedBox(
          height: 62,
          child: Align(
            alignment: Alignment.bottomCenter,
            child: BurbujaNota(
                nota: nota,
                invitar: invitar,
                alPulsar: alPulsar,
                ancho: 92,
                alEtiqueta: (u) => abrirPerfil(context, u)),
          ),
        ),
        GestureDetector(
          onTap: hay && alVerHistorias != null ? alVerHistorias : alPulsar,
          onLongPress: alAbrirPerfil,
          child: SizedBox(
            height: conHistorias ? 84 : 72,
            child: Center(
              // margen alrededor de la foto para que el «+» quede dentro (y reciba el toque)
              child: Stack(clipBehavior: Clip.none, children: [
                Padding(padding: const EdgeInsets.all(6), child: avatar),
                if (nota != null && nota!.meGusta && !nota!.esMia)
                  const Positioned(right: 2, bottom: 4,
                      child: Icon(Icons.favorite_rounded, size: 18, color: Color(0xFFFF3B5C), semanticLabel: 'Te gusta')),
                if (alCrearHistoria != null)
                  Positioned(right: 0, bottom: 0, child: BotonNuevaHistoria(alPulsar: alCrearHistoria!, lado: 26, latir: !hay)),
              ]),
            ),
          ),
        ),
        const SizedBox(height: 5),
        Text(nombre, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: C.texto2)),
      ]),
    );
  }
}

/// Lo de Inicio: el aviso de la semana (una vez por semana, solo si pasó algo) y la fila de notas de
/// mis amigos (solo si alguno tiene una). Sin sesión o sin nada que decir, no ocupa lugar.
class PerfilSocialInicio extends StatefulWidget {
  const PerfilSocialInicio({super.key});

  @override
  State<PerfilSocialInicio> createState() => _PerfilSocialInicioState();
}

class _PerfilSocialInicioState extends State<PerfilSocialInicio> {
  PerfilSocialApi? _api;
  ActividadPerfil? _semana;
  String _cuenta = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final sesion = Caudal.leer(context).cuenta.sesion;
    final cuenta = sesion == null || sesion.acceso.isEmpty ? '' : sesion.userId;
    if (cuenta == _cuenta) return;
    _cuenta = cuenta;
    _api = cuenta.isEmpty ? null : PerfilSocialApi.de(sesion!);
    _semana = null;
    if (_api != null) _avisoSemanal();
  }

  Future<void> _avisoSemanal() async {
    final api = _api;
    if (api == null) return;
    try {
      final a = await api.actividad(dias: 7);
      if (a == null || !a.hayAlgo || !mounted) return;
      if (!await PreferenciasPerfilSocial.tocaResumen(_cuenta, DateTime.now())) return;
      if (mounted) setState(() => _semana = a);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final api = _api;
    if (api == null) return const SizedBox.shrink();
    final semana = _semana;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      AnimatedSize(
        duration: Mov.normal,
        curve: Mov.curva,
        child: semana == null
            ? const SizedBox(width: double.infinity)
            : AvisoSemanaPerfil(
                actividad: semana,
                alAbrir: () {
                  setState(() => _semana = null);
                  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PerfilPagina()));
                },
                alCerrar: () => setState(() => _semana = null),
              ),
      ),
      FilaNotas(
          key: ValueKey(_cuenta),
          api: api,
          historiasApi: historiasApiDe(context),
          miNombre: Caudal.leer(context).cuenta.usuario),
    ]);
  }
}

/// «Esta semana 3 personas vieron tu perfil y a 2 les gustó tu nota.»
class AvisoSemanaPerfil extends StatelessWidget {
  const AvisoSemanaPerfil({super.key, required this.actividad, this.alAbrir, this.alCerrar});
  final ActividadPerfil actividad;
  final VoidCallback? alAbrir;
  final VoidCallback? alCerrar;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.s, Esp.lado, Esp.s),
        child: Pulsable(
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: alAbrir,
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                gradient: LinearGradient(colors: [C.acento.withValues(alpha: 0.22), C.violeta.withValues(alpha: 0.18)]),
                border: Border.all(color: C.acento.withValues(alpha: 0.35)),
              ),
              child: Row(children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: C.acento.withValues(alpha: 0.2)),
                  child: Icon(Icons.auto_graph_rounded, color: C.acento),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Tu perfil esta semana', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: C.texto2)),
                    const SizedBox(height: 2),
                    Text(actividad.frase, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, height: 1.25)),
                  ]),
                ),
                if (alCerrar != null)
                  IconButton(tooltip: 'Cerrar', icon: const Icon(Icons.close_rounded, size: 20), onPressed: alCerrar),
              ]),
            ),
          ),
        ),
      );
}
