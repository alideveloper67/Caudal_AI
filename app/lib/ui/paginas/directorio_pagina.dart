import 'dart:async';

import 'package:flutter/material.dart';

import '../../nucleo/escuchando_ahora.dart' show Escuchando;
import '../../nucleo/historias.dart' show GrupoHistorias, HistoriasApi;
import '../../nucleo/nube.dart';
import '../../nucleo/seguidores.dart';
import '../../nucleo/social.dart';
import '../comunes.dart';
import '../plataforma.dart' show Haptico;
import '../premium/marcos.dart';
import '../servicios.dart';
import '../tema.dart';
import 'chat_musical_ui.dart' show BarrasSonando, EscuchandoAmigos;
import 'historias_ui.dart' show AroHistorias, abrirHistorias, historiasApiDe;
import 'perfil_comun.dart';

/// «Perfiles de Caudal»: tarjetas con buscador y paginación al llegar al final. Desde la tarjeta se puede
/// seguir, enviar solicitud, dar me gusta, ver sus historias y escuchar lo que suena (si es amigo y lo
/// muestra). Una columna en el teléfono; dos desde 600 px.
class DirectorioPagina extends StatefulWidget {
  const DirectorioPagina({super.key});

  /// Desde este ancho la lista pasa a dos columnas.
  static const anchoDosColumnas = 600.0;

  @override
  State<DirectorioPagina> createState() => _DirectorioPaginaState();
}

class _DirectorioPaginaState extends State<DirectorioPagina> {
  static const _tanda = 24;
  final _campo = TextEditingController();
  final _scroll = ScrollController();
  Timer? _espera;
  Social? _social;
  SeguidoresApi? _segApi;
  HistoriasApi? _historiasApi;
  List<PerfilTarjeta> _lista = [];
  bool _cargando = true;
  bool _masCargando = false;
  bool _fin = false;
  Object? _error;
  String _busqueda = '';
  int _vuelta = 0; // descarta respuestas de búsquedas anteriores

  // seguir sin ser amigos: un control por persona, pedido la primera vez que se pinta su tarjeta
  final _seg = <String, SeguimientoControl>{};
  final _segPidiendo = <String>{};
  // historias vigentes de mis amigos (una sola llamada), por usuario
  Map<String, GrupoHistorias> _historias = const {};

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 500) _mas();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _social = socialDe(context);
      final sesion = _social?.sesion;
      _segApi = sesion == null ? null : SeguidoresApi(sesion);
      _historiasApi = sesion == null ? null : historiasApiDe(context);
      // lo que suenan mis amigos (la misma lista del chat, como mucho cada 45 s)
      EscuchandoAmigos.i.refrescar(sesion);
      _cargarHistorias();
      _cargar();
    });
  }

  @override
  void dispose() {
    _espera?.cancel();
    _campo.dispose();
    _scroll.dispose();
    for (final c in _seg.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _cargarHistorias() async {
    final api = _historiasApi;
    if (api == null) return;
    try {
      final grupos = await api.amigos();
      if (!mounted) return;
      setState(() => _historias = {for (final g in grupos) g.usuario.toLowerCase(): g});
    } catch (_) {
      // sin red: las tarjetas salen sin aro
    }
  }

  Future<void> _cargar() async {
    final social = _social;
    if (social == null) {
      setState(() {
        _cargando = false;
        _error = const SinConexion();
      });
      return;
    }
    final v = ++_vuelta;
    setState(() {
      _cargando = true;
      _error = null;
      _fin = false;
    });
    try {
      final l = await social.explorarPerfiles(busqueda: _busqueda, limite: _tanda);
      if (!mounted || v != _vuelta) return;
      setState(() {
        _lista = l;
        _fin = l.length < _tanda;
        _cargando = false;
      });
    } catch (e) {
      if (!mounted || v != _vuelta) return;
      setState(() {
        _error = e;
        _cargando = false;
      });
    }
  }

  Future<void> _refrescar() async {
    EscuchandoAmigos.i.refrescar(_social?.sesion, forzar: true);
    for (final c in _seg.values) {
      c.cargar();
    }
    _cargarHistorias();
    await _cargar();
  }

  Future<void> _mas() async {
    final social = _social;
    if (social == null || _masCargando || _fin || _cargando || _error != null) return;
    final v = _vuelta;
    setState(() => _masCargando = true);
    try {
      final l = await social.explorarPerfiles(busqueda: _busqueda, limite: _tanda, desde: _lista.length);
      if (!mounted || v != _vuelta) return;
      final ids = {for (final x in _lista) x.id};
      setState(() {
        _lista = [..._lista, ...l.where((x) => ids.add(x.id))];
        _fin = l.length < _tanda;
        _masCargando = false;
      });
    } catch (_) {
      if (mounted && v == _vuelta) {
        setState(() => _masCargando = false);
        Caudal.leer(context).avisar('No se pudieron cargar más perfiles. Sigue bajando para reintentar.');
      }
    }
  }

  void _alEscribir(String t) {
    _espera?.cancel();
    _espera = Timer(const Duration(milliseconds: 450), () {
      if (t.trim() == _busqueda) return;
      _busqueda = t.trim();
      _cargar();
    });
  }

  void _cambiar(PerfilTarjeta antes, PerfilTarjeta despues) {
    final i = _lista.indexWhere((x) => x.id == antes.id);
    if (i >= 0 && mounted) setState(() => _lista = [..._lista]..[i] = despues);
  }

  Future<void> _like(PerfilTarjeta p) async {
    final social = _social;
    if (social == null || p.esMio) return;
    final di = !p.diLike;
    _cambiar(p, p.conLike(di, (p.likes + (di ? 1 : -1)).clamp(0, 1 << 30)));
    try {
      final total = di ? await social.darLike(p.id) : await social.quitarLike(p.id);
      final actual = _lista.firstWhere((x) => x.id == p.id, orElse: () => p);
      _cambiar(actual, actual.conLike(di, total));
    } catch (e) {
      final actual = _lista.firstWhere((x) => x.id == p.id, orElse: () => p);
      _cambiar(actual, p);
      if (mounted) Caudal.leer(context).avisar(Social.error(e));
    }
  }

  Future<void> _amistad(PerfilTarjeta p) async {
    final social = _social;
    final s = Caudal.leer(context);
    if (social == null) return;
    if (p.relacion == Relacion.amigo || p.relacion == Relacion.enviada) {
      return _abrir(p);
    }
    try {
      final r = await social.enviarSolicitud(p.id);
      s.avisar(Social.resultadoSolicitud(r, p.visible));
      final actual = _lista.firstWhere((x) => x.id == p.id, orElse: () => p);
      _cambiar(actual, actual.conRelacion(Social.relacionTras(r)));
    } catch (e) {
      s.avisar(Social.error(e));
    }
  }

  /// El control de seguir de esa persona (se pide al servidor la primera vez).
  SeguimientoControl? _control(PerfilTarjeta p) {
    final api = _segApi;
    if (api == null || p.esMio) return null;
    return _seg.putIfAbsent(p.usuario, () {
      final c = SeguimientoControl(api, p.usuario);
      _segPidiendo.add(p.usuario);
      c.cargar().whenComplete(() {
        if (mounted) setState(() => _segPidiendo.remove(p.usuario));
      });
      return c;
    });
  }

  Future<void> _seguir(SeguimientoControl c) async {
    final aviso = await c.alternar();
    if (aviso != null && mounted) Caudal.leer(context).avisar(aviso);
  }

  Future<void> _abrir(PerfilTarjeta p) async {
    await abrirPerfil(context, p.usuario);
    // al volver puede haber cambiado (empezó a seguirle desde su perfil)
    _seg[p.usuario]?.cargar();
  }

  Future<void> _verHistorias(GrupoHistorias g) async {
    final api = _historiasApi;
    if (api == null) return;
    final r = await abrirHistorias(context, grupos: [g], api: api, puedeResponder: (_) => true);
    if (!mounted || r == null) return;
    setState(() {
      final m = {..._historias};
      if (r.isEmpty) {
        m.remove(g.usuario.toLowerCase());
      } else {
        m[g.usuario.toLowerCase()] = r.first;
      }
      _historias = m;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Perfiles de Caudal', style: estiloTituloBarra)),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.s, Esp.lado, Esp.m),
          child: TextField(
            controller: _campo,
            onChanged: _alEscribir,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'Busca por nombre o usuario',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _campo.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Borrar búsqueda',
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () {
                        _campo.clear();
                        _busqueda = '';
                        setState(() {});
                        _cargar();
                      }),
              filled: true,
              fillColor: C.superficie2,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: BorderSide.none),
            ),
          ),
        ),
        Expanded(child: _cuerpo()),
      ]),
    );
  }

  Widget _tarjeta(int i) {
    final p = _lista[i];
    final control = _control(p);
    final grupo = _historias[p.usuario.toLowerCase()];
    Widget tarjeta(Seguimiento? d, bool ocupado) => ValueListenableBuilder<Map<String, Escuchando>>(
          valueListenable: EscuchandoAmigos.i,
          builder: (context, _, _) {
            // lo que suena solo llega de amigos que lo muestran (lo decide el servidor)
            final e = p.relacion == Relacion.amigo ? EscuchandoAmigos.i.de(p.id) : null;
            return TarjetaPerfil(
              perfil: p,
              alAbrir: () => _abrir(p),
              alLike: p.esMio ? null : () => _like(p),
              alAmistad: () => _amistad(p),
              seguimiento: d,
              seguirCargando: _segPidiendo.contains(p.usuario),
              seguirOcupado: ocupado,
              alSeguir: control == null ? null : () => _seguir(control),
              escuchando: e,
              alEscuchar: e == null ? null : () => Caudal.leer(context).reproducirPista(context, e.pista),
              historias: grupo,
              alHistorias: grupo == null ? null : () => _verHistorias(grupo),
            );
          },
        );
    return Entrada(
      indice: i % 6,
      child: control == null
          ? tarjeta(null, false)
          : ListenableBuilder(listenable: control, builder: (context, _) => tarjeta(control.dato, control.ocupado)),
    );
  }

  Widget _cuerpo() {
    if (_cargando) return const Center(child: CircularProgressIndicator());
    if (_error != null && _lista.isEmpty) return errorAmable(_error!, _cargar);
    if (_lista.isEmpty) {
      return Vacio(
        icono: Icons.groups_2_rounded,
        titulo: _busqueda.isEmpty ? 'Aún no hay perfiles públicos' : 'No encontramos a nadie',
        texto: _busqueda.isEmpty
            ? 'Cuando alguien haga público su perfil, aparecerá aquí. ¡Tú puedes ser el primero desde «Editar perfil»!'
            : 'Prueba con otro nombre. Si buscas a alguien en concreto, escribe su usuario exacto en Amigos.',
      );
    }
    return LayoutBuilder(builder: (context, caja) {
      final dos = caja.maxWidth >= DirectorioPagina.anchoDosColumnas;
      // en pantallas muy anchas no se estira: una franja cómoda al centro
      final lado = dos ? ((caja.maxWidth - 960) / 2).clamp(Esp.lado, double.infinity) : Esp.lado;
      return RefreshIndicator(
        onRefresh: _refrescar,
        child: CustomScrollView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(lado, Esp.xs, lado, 0),
              sliver: dos
                  ? SliverGrid.builder(
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 2,
                        mainAxisExtent: TarjetaPerfil.altoEnRejilla,
                        crossAxisSpacing: Esp.l,
                        mainAxisSpacing: Esp.l,
                      ),
                      itemCount: _lista.length,
                      itemBuilder: (_, i) => _tarjeta(i),
                    )
                  : SliverList.separated(
                      itemCount: _lista.length,
                      separatorBuilder: (_, _) => const SizedBox(height: Esp.l),
                      itemBuilder: (_, i) => _tarjeta(i),
                    ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 28),
                child: Center(
                  child: _masCargando
                      ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5))
                      : _fin
                          ? const Text('Eso es todo por ahora', style: estiloDetalle)
                          : const SizedBox.shrink(),
                ),
              ),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 90)),
          ],
        ),
      );
    });
  }
}

/// La tarjeta de una persona en el directorio: su fondo arriba, la foto encima (con el aro si tiene
/// historias), quién es, qué suena ahora, sus cifras y dos botones grandes: «Seguir» y «Agregar».
///
/// Con alto fijo (la rejilla de dos columnas) reparte el espacio y deja los botones abajo; sin alto
/// fijo (la lista del teléfono) mide lo justo.
class TarjetaPerfil extends StatelessWidget {
  const TarjetaPerfil({
    super.key,
    required this.perfil,
    required this.alAbrir,
    this.alLike,
    this.alAmistad,
    this.seguimiento,
    this.seguirCargando = false,
    this.seguirOcupado = false,
    this.alSeguir,
    this.escuchando,
    this.alEscuchar,
    this.historias,
    this.alHistorias,
  });

  /// Alto de cada tarjeta en la rejilla de dos columnas.
  static const altoEnRejilla = 384.0;

  static const _alto = 76.0; // la franja del fondo
  static const _radioFoto = 32.0; // foto de 64
  static const _radio = 24.0;

  final PerfilTarjeta perfil;
  final VoidCallback alAbrir;
  final VoidCallback? alLike;
  final VoidCallback? alAmistad;

  /// Lo de seguir. Mientras llega ([seguirCargando]) el botón sale apagado; si no llega (sin red o
  /// sin poder seguir), solo queda «Agregar».
  final Seguimiento? seguimiento;
  final bool seguirCargando;
  final bool seguirOcupado;
  final VoidCallback? alSeguir;

  /// Lo que suena ahora (solo amigos que lo muestran); tocarlo lo reproduce.
  final Escuchando? escuchando;
  final VoidCallback? alEscuchar;

  /// Sus historias vigentes (el aro de la foto) y cómo verlas.
  final GrupoHistorias? historias;
  final VoidCallback? alHistorias;

  @override
  Widget build(BuildContext context) {
    final p = perfil;
    final color = colorDelPerfil(p.colorPerfil);
    final fondo = Color.alphaBlend(color.withValues(alpha: 0.07), C.superficie);
    return Pulsable(
      escala: 0.985,
      child: Material(
        color: fondo,
        borderRadius: BorderRadius.circular(_radio),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: alAbrir,
          child: LayoutBuilder(builder: (context, caja) {
            final fijo = caja.hasBoundedHeight;
            final medio = _medio(context, color);
            return Stack(children: [
              // el fondo del perfil arriba; sin imagen, un degradado de su color
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                child: FondoBanner(color: color, bannerUrl: p.bannerUrl, alto: _alto, velo: 0.25),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(Esp.l, _alto - 42, Esp.l, Esp.l),
                child: Column(
                  mainAxisSize: fijo ? MainAxisSize.max : MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Align(alignment: Alignment.centerLeft, child: _foto(color, fondo)),
                    const SizedBox(height: Esp.s),
                    if (fijo)
                      // si algo no cabe se recorta abajo en vez de romper la tarjeta
                      Expanded(
                        child: SingleChildScrollView(physics: const NeverScrollableScrollPhysics(), child: medio),
                      )
                    else
                      medio,
                    const SizedBox(height: Esp.m),
                    _cifras(),
                    const SizedBox(height: Esp.m),
                    _botones(color),
                  ],
                ),
              ),
            ]);
          }),
        ),
      ),
    );
  }

  Widget _foto(Color color, Color fondo) {
    final g = historias;
    final hay = g != null && !g.vacio;
    final avatar = Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(shape: BoxShape.circle, color: fondo),
      child: AvatarPerfil(
          nombre: perfil.visible, fotoUrl: perfil.fotoUrl, marco: perfil.marco, userId: perfil.id, color: color, radio: _radioFoto),
    );
    return SizedBox(
      width: 84,
      height: 84,
      child: Center(
        child: Hero(
          tag: 'avatar_${perfil.id}',
          child: AroHistorias(
            hay: hay,
            sinVer: g?.haySinVer ?? false,
            radio: _radioFoto + 3,
            alPulsar: hay ? alHistorias : null,
            etiqueta: hay ? 'Ver las historias de ${perfil.visible}' : null,
            child: avatar,
          ),
        ),
      ),
    );
  }

  /// Nombre, usuario, distinciones, bio y lo que suena.
  Widget _medio(BuildContext context, Color color) {
    final p = perfil;
    final e = escuchando;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      NombreEfecto(p.visible,
          efecto: p.efectoNombre,
          estilo: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, letterSpacing: -0.2, height: 1.2)),
      const SizedBox(height: 2),
      Text('@${p.usuario}', maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
      if (p.titulos.isNotEmpty || p.fundador || p.esArtista) ...[
        const SizedBox(height: Esp.s),
        DistincionesPerfil(
            titulos: p.titulos, fundador: p.fundador, artista: p.esArtista, compacto: true, alineacion: WrapAlignment.start),
      ],
      const SizedBox(height: Esp.s),
      Text(p.bio.isEmpty ? 'Sin descripción todavía.' : p.bio,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 13.5, height: 1.3, color: p.bio.isEmpty ? C.texto3 : C.texto2)),
      if (e != null) ...[
        const SizedBox(height: Esp.m),
        _Escuchando(e: e, nombre: p.visible, color: color, alPulsar: alEscuchar),
      ],
    ]);
  }

  /// «312 seguidores · 3 canciones» y el corazón con su número.
  Widget _cifras() {
    final p = perfil;
    final d = seguimiento;
    final partes = <String>[
      if (d != null) '${numeroCorto(d.seguidores)} ${d.seguidores == 1 ? 'seguidor' : 'seguidores'}',
      if (p.numSubidas > 0) '${numeroCorto(p.numSubidas)} ${p.numSubidas == 1 ? 'canción' : 'canciones'}',
    ];
    return SizedBox(
      height: 32,
      child: Row(children: [
        Expanded(
          child: Text(partes.isEmpty ? ' ' : partes.join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: C.texto2)),
        ),
        if (alLike != null)
          BotonLike(di: p.diLike, total: p.likes, alPulsar: alLike, compacto: true)
        else
          Text('${p.likes} me gusta', style: estiloDetalle),
      ]),
    );
  }

  Widget _botones(Color color) {
    final p = perfil;
    if (p.esMio) return const SizedBox.shrink();
    final d = seguimiento;
    // si llegó la respuesta y no se le puede seguir (perfil de menor, bloqueos…), solo queda «Agregar»
    final sinSeguir = alSeguir == null || (d == null ? !seguirCargando : !d.mostrarBoton);
    final amistad = alAmistad == null ? null : _BotonAmistadTarjeta(relacion: p.relacion, alPulsar: alAmistad!);
    if (sinSeguir) return amistad ?? const SizedBox.shrink();
    final seguir = _BotonSeguirTarjeta(
      sigo: d?.loSigo ?? false,
      meSigue: d?.meSigue ?? false,
      color: color,
      // apagado mientras llega lo que dice el servidor
      alPulsar: d == null || seguirOcupado ? null : alSeguir,
    );
    if (amistad == null) return seguir;
    return Row(children: [
      Expanded(child: seguir),
      const SizedBox(width: Esp.s),
      Expanded(child: amistad),
    ]);
  }
}

/// La fila «Escuchando ahora» de la tarjeta: ondas animadas, título · artista y un toque para sonarla.
class _Escuchando extends StatelessWidget {
  const _Escuchando({required this.e, required this.nombre, required this.color, required this.alPulsar});
  final Escuchando e;
  final String nombre;
  final Color color;
  final VoidCallback? alPulsar;

  @override
  Widget build(BuildContext context) {
    final tono = Color.lerp(color, C.texto, 0.35)!;
    return Semantics(
      button: true,
      label: '$nombre está escuchando ${e.titulo}${e.artista.isEmpty ? '' : ', de ${e.artista}'}. Toca para reproducirla',
      excludeSemantics: true,
      child: Material(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: alPulsar,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Esp.m, 9, Esp.s, 9),
            child: Row(children: [
              BarrasSonando(color: tono, alto: 12),
              const SizedBox(width: Esp.s),
              Expanded(
                child: Text.rich(
                  TextSpan(children: [
                    TextSpan(text: e.titulo, style: const TextStyle(fontWeight: FontWeight.w700, color: C.texto)),
                    if (e.artista.isNotEmpty) TextSpan(text: ' · ${e.artista}', style: const TextStyle(color: C.texto2)),
                  ]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, height: 1.25),
                ),
              ),
              Icon(Icons.play_arrow_rounded, size: 20, color: tono),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Texto legible encima de un color.
Color _textoSobre(Color c) => c.computeLuminance() > 0.45 ? const Color(0xFF111111) : Colors.white;

/// Un botón grande de la tarjeta: relleno (lo principal) o tonal; el texto se encoge si no cabe.
class _BotonGrande extends StatelessWidget {
  const _BotonGrande({required this.texto, required this.icono, required this.alPulsar, this.relleno});
  final String texto;
  final IconData icono;
  final VoidCallback? alPulsar;

  /// Color de relleno; null = tonal (discreto).
  final Color? relleno;

  @override
  Widget build(BuildContext context) {
    final fondo = relleno ?? C.superficie3.withValues(alpha: 0.7);
    final tinta = relleno == null ? C.texto : _textoSobre(relleno!);
    return FilledButton(
      onPressed: alPulsar == null
          ? null
          : () {
              Haptico.seleccion();
              alPulsar!();
            },
      style: FilledButton.styleFrom(
        backgroundColor: fondo,
        foregroundColor: tinta,
        disabledBackgroundColor: relleno == null ? C.superficie3.withValues(alpha: 0.4) : relleno!.withValues(alpha: 0.4),
        disabledForegroundColor: tinta.withValues(alpha: 0.6),
        minimumSize: const Size.fromHeight(44),
        padding: const EdgeInsets.symmetric(horizontal: Esp.m),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        // con la letra del tema (un TextStyle suelto caería en la del sistema)
        textStyle: (Theme.of(context).textTheme.labelLarge ?? const TextStyle())
            .copyWith(fontSize: 14.5, fontWeight: FontWeight.w800),
        elevation: 0,
      ),
      child: AnimatedSwitcher(
        duration: Mov.rapido,
        child: FittedBox(
          key: ValueKey(texto),
          fit: BoxFit.scaleDown,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icono, size: 18),
            const SizedBox(width: 6),
            Text(texto),
          ]),
        ),
      ),
    );
  }
}

/// «Seguir» (relleno con el color del perfil) o «Siguiendo» (tonal). Seguir no los hace amigos.
class _BotonSeguirTarjeta extends StatelessWidget {
  const _BotonSeguirTarjeta({required this.sigo, required this.meSigue, required this.color, required this.alPulsar});
  final bool sigo;
  final bool meSigue;
  final Color color;
  final VoidCallback? alPulsar;

  @override
  Widget build(BuildContext context) => Semantics(
        toggled: sigo,
        hint: sigo ? 'Toca para dejar de seguir' : 'Verás lo que comparte. No los hace amigos.',
        child: _BotonGrande(
          texto: sigo ? 'Siguiendo' : (meSigue ? 'Seguir de vuelta' : 'Seguir'),
          icono: sigo ? Icons.check_rounded : Icons.add_rounded,
          relleno: sigo ? null : color,
          alPulsar: alPulsar,
        ),
      );
}

/// «Agregar», «Enviada» o «Amigos» (tonales; los dos últimos abren su perfil) y «Aceptar» (relleno de
/// acento: hay una solicitud esperando).
class _BotonAmistadTarjeta extends StatelessWidget {
  const _BotonAmistadTarjeta({required this.relacion, required this.alPulsar});
  final String relacion;
  final VoidCallback alPulsar;

  @override
  Widget build(BuildContext context) {
    final (texto, icono, principal, activo) = switch (relacion) {
      Relacion.amigo => ('Amigos', Icons.people_alt_rounded, false, true),
      Relacion.enviada => ('Enviada', Icons.schedule_send_rounded, false, true),
      Relacion.recibida => ('Aceptar', Icons.check_rounded, true, true),
      Relacion.bloqueado => ('Bloqueado', Icons.block_rounded, false, false),
      _ => ('Agregar', Icons.person_add_alt_1_rounded, false, true),
    };
    return _BotonGrande(
      texto: texto,
      icono: icono,
      relleno: principal ? C.acento : null,
      alPulsar: activo ? alPulsar : null,
    );
  }
}
