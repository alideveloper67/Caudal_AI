import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderSliver;

import '../../nucleo/chat.dart';
import '../../nucleo/escuchando_ahora.dart' show Escuchando;
import '../../nucleo/nube.dart';
import '../../nucleo/social.dart';
import '../comunes.dart';
import '../servicios.dart';
import '../tema.dart';
import 'compartir_perfil.dart';
import 'mensajes_pagina.dart';
import 'perfil_comun.dart';
import 'perfil_editar_pagina.dart';
import 'perfil_listas.dart';
import '../../nucleo/premium.dart';
import '../premium/marcos.dart';
import '../premium/nombre_color.dart';
import '../premium/portada_perfil_ui.dart';
import '../premium/distintivos_donador_ui.dart' show InsigniaDonadorPerfil;
import '../premium/fondo_perfil_donador.dart';
import '../premium/cancion_perfil_ui.dart' show CancionDePerfil;
import '../../nucleo/logros_vigia.dart';
import '../logros_vitrina.dart';
import '../../nucleo/cumpleanos.dart';
import '../../nucleo/perfil_social.dart';
import 'perfil_mural.dart';
import 'perfil_social_ui.dart';
import 'estadisticas_perfil_ui.dart' show SeccionEstadisticasPerfil;
import 'historias_ui.dart' show HistoriasEnAvatar;
import 'historias_destacadas_ui.dart' show FilaDestacadas;
import 'adn_musical_pagina.dart' show BotonAdnMusical;
import '../../nucleo/cosmeticos.dart';
import '../../nucleo/temporadas.dart';
import '../temporadas_ui.dart';
import 'chat_musical_ui.dart' show BarrasSonando, EscuchandoAmigos, LoQueLosDosAman;
import '../compatibilidad_ui.dart';
import '../../nucleo/compatibilidad.dart' show HuellaMusical;
import '../../nucleo/seguidores.dart';
import 'seguidores_ui.dart';
import '../momento_ui.dart' show RachaMomentoPerfil;
import '../plataforma.dart' show Haptico;
import '../../nucleo/redes_perfil.dart' show RedesPerfilApi;
import 'redes_perfil_ui.dart' show RedesDePerfil;

/// El perfil de una persona. Sin [usuario] abre el perfil propio (con el
/// botón para editarlo); con un usuario, el de esa persona (con amistad,
/// me gusta, bloquear y su música subida).
class PerfilPagina extends StatefulWidget {
  const PerfilPagina({super.key, this.usuario});

  /// Usuario de Caudal (sin @). `null` = mi propio perfil.
  final String? usuario;

  @override
  State<PerfilPagina> createState() => _PerfilPaginaState();
}

class _PerfilPaginaState extends State<PerfilPagina> {
  Perfil? _perfil;
  Object? _error;
  bool _cargando = true;
  bool _noExiste = false;
  bool _ocupado = false; // amistad en curso
  bool _likeOcupado = false;
  Social? _social;
  Object _marcaFoto = DateTime.now().millisecondsSinceEpoch;

  // lo social para todos (supabase/perfil_social.sql): nota, presentación, racha, vitrina, ánimo...
  PerfilSocialApi? _api;
  PerfilSocial? _ps;
  ActividadPerfil? _actividad;
  // temporadas (supabase/temporadas.sql): el marco de temporada y las insignias de otra persona
  TemporadaDe? _temporada;
  bool _visitaAnotada = false;
  final _recargarMural = ValueNotifier<int>(0);
  // las pestañas: la fila va en su sitio dentro de la lista y, al llegar a la barra de arriba, pasan a ella
  // (así no queda hueco sobre ellas mientras no están fijas, y se pueden tocar junto a «volver»)
  final _scroll = ScrollController();
  final _clavePestanas = GlobalKey();
  bool _fijas = false;
  // seguir sin ser amigos (supabase/seguidores.sql): lo comparten el botón y los contadores
  SeguimientoControl? _seg;
  // la pestaña elegida (Música, Actividad, Mural): se recuerda mientras la pantalla está abierta
  int _pestana = 0;
  // ya se intentó pedir lo social (para distinguir «cargando» de «no llegó»)
  bool _socialListo = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _social = socialDe(context);
      final sesion = _social?.sesion;
      _api = sesion == null ? null : PerfilSocialApi.de(sesion);
      _seg = SeguimientoControl(sesion == null ? null : SeguidoresApi(sesion), _usuario);
      _cargar();
    });
  }

  @override
  void dispose() {
    _recargarMural.dispose();
    _scroll.dispose();
    _seg?.dispose();
    super.dispose();
  }

  /// Pide lo social del perfil. En el mío, además, la actividad de la semana; en el de otra persona,
  /// anota la visita (una sola vez por apertura; el servidor no cuenta repetidas en 6 horas).
  Future<void> _cargarSocial(Perfil p) async {
    if (!p.esMio && (!p.privado || p.relacion == Relacion.amigo)) {
      Temporadas.i.de(p.usuario).then((t) {
        if (mounted && t != null) setState(() => _temporada = t);
      });
    }
    final api = _api;
    if (api == null || (p.privado && !p.esMio)) {
      if (mounted && !_socialListo) setState(() => _socialListo = true);
      return;
    }
    try {
      if (p.esMio) {
        await api.revisarCompleto();
        // mi huella musical para la compatibilidad con mis amigos (como mucho cada 12 horas)
        if (mounted) {
          final s = Caudal.leer(context);
          HuellaMusical.actualizar(s.cuenta.sesion, s.coleccion);
        }
      }
      final r = await Future.wait<Object?>([
        api.de(p.usuario),
        if (p.esMio) api.actividad(dias: 7),
      ]);
      if (!mounted) return;
      setState(() {
        _ps = r[0] as PerfilSocial?;
        if (p.esMio) _actividad = r[1] as ActividadPerfil?;
      });
    } catch (_) {
      // sin red: el perfil se ve como siempre
    }
    if (mounted && !_socialListo) setState(() => _socialListo = true);
    if (!p.esMio && !_visitaAnotada) {
      _visitaAnotada = true;
      await api.registrarVisita(p.usuario);
    }
  }

  /// ¿Ya subió la fila de pestañas hasta la barra de arriba? Entonces se ve la copia fija.
  void _alDesplazar() {
    final ctx = _clavePestanas.currentContext;
    final sliver = ctx?.findAncestorRenderObjectOfType<RenderSliver>();
    final fijas = sliver != null &&
        _scroll.hasClients &&
        _scroll.offset > 0 &&
        _scroll.offset >= sliver.constraints.precedingScrollExtent - MediaQuery.paddingOf(context).top - kToolbarHeight;
    if (fijas != _fijas) setState(() => _fijas = fijas);
  }

  void _guardado(PerfilSocial? nuevo) {
    if (nuevo != null && mounted) setState(() => _ps = nuevo);
  }

  Future<void> _conApi(Future<void> Function(PerfilSocialApi api) accion) async {
    final api = _api;
    if (api == null) {
      _aviso(textoSinConexion(context));
      return;
    }
    try {
      await accion(api);
    } catch (e) {
      if (mounted) _aviso(Social.error(e));
    }
  }

  Future<void> _tocarNota() async {
    final p = _perfil;
    final api = _api;
    final ps = _ps;
    if (p == null || api == null) return;
    final n = ps?.nota;
    if (n == null) {
      if (!p.esMio) return;
      final nueva = await publicarNota(context, api, perfilPublico: p.publico);
      if (nueva != null && mounted) {
        _aviso('Tu nota ya está arriba de tu foto durante 24 horas.');
        _cargarSocial(p);
      }
      return;
    }
    // la escucha se anota al darle a «Escuchar» dentro de la hoja
    await verNota(context, api, n,
        usuario: p.usuario,
        nombre: p.visible,
        puedeReaccionar: p.relacion == Relacion.amigo,
        perfilPublico: p.publico, alCambiar: (nueva) {
      if (!mounted) return;
      setState(() => _ps = _ps?.copiar(nota: nueva));
      if (p.esMio) _cargarSocial(p);
    });
  }

  Future<void> _editarAnimo() async {
    final r = await elegirAnimo(context, _ps?.animo);
    if (r == null) return;
    await _conApi((api) async => _guardado(await api.guardarAnimo(r.animo)));
  }

  Future<void> _editarPresentacion() async {
    final r = await elegirPresentacion(context, _ps?.presentacion);
    if (r == null) return;
    await _conApi((api) async => _guardado(await api.guardarPresentacion(r.presentacion)));
  }

  Future<void> _editarVitrina() async {
    final p = _perfil;
    final social = _social;
    if (p == null) return;
    final listas = social == null ? const <ListaPerfil>[] : await social.listasDePerfil(p.usuario);
    if (!mounted) return;
    final v = await elegirVitrina(context, _ps?.vitrina ?? const [], listas);
    if (v == null) return;
    await _conApi((api) async => _guardado(await api.guardarVitrina(v)));
  }

  Future<void> _alPaso(String paso) async {
    switch (paso) {
      case 'foto' || 'descripcion':
        return _editar();
      case 'nota':
        return _tocarNota();
      case 'vitrina':
        return _editarVitrina();
      case 'presentacion':
        return _editarPresentacion();
      case 'animo':
        return _editarAnimo();
    }
  }

  Future<void> _dedicarCumple() async {
    final p = _perfil;
    final api = _api;
    if (p == null || api == null) return;
    if (await dedicarEnMural(context, api, usuario: p.usuario, nombre: p.visible, cumple: true) && mounted) {
      _aviso('Tu canción de cumpleaños quedó en el mural de ${p.visible}. 🎉');
      _recargarMural.value++;
    }
  }

  String get _usuario => widget.usuario ?? Caudal.leer(context).cuenta.usuario;

  Future<void> _cargar({bool silencioso = false}) async {
    final social = _social;
    if (social == null) {
      setState(() {
        _cargando = false;
        _error = const SinConexion();
      });
      return;
    }
    if (!silencioso) setState(() => _cargando = true);
    try {
      final p = await social.verPerfil(_usuario);
      if (!mounted) return;
      setState(() {
        _perfil = p;
        _noExiste = p == null;
        _error = null;
        _cargando = false;
      });
      if (p != null) {
        _cargarSocial(p);
        _seg?.cargar();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _cargando = false;
      });
    }
  }

  void _aviso(String t) => Caudal.leer(context).avisar(t);

  // ------------------------------------------------------------ acciones

  Future<void> _amistad() async {
    final p = _perfil;
    final social = _social;
    if (p == null || social == null || _ocupado) return;
    switch (p.relacion) {
      case Relacion.amigo:
        return _escribir();
      case Relacion.enviada:
        final si = await confirmar(context, '¿Cancelar la solicitud?',
            'Se retirará la solicitud que le enviaste a ${p.visible}.', si: 'Cancelar solicitud');
        if (!si) return;
        await _hacer(() async {
          await social.cancelarSolicitud(p.id);
          return Relacion.ninguna;
        }, 'Solicitud cancelada.');
      default:
        // «Agregar» y «Aceptar solicitud»: si la otra persona ya la había enviado, se aceptan solas
        await _hacer(() async {
          final r = await social.enviarSolicitud(p.id);
          _aviso(Social.resultadoSolicitud(r, p.visible));
          return Social.relacionTras(r);
        }, null);
    }
  }

  Future<void> _hacer(Future<String> Function() accion, String? aviso) async {
    setState(() => _ocupado = true);
    try {
      final nueva = await accion();
      if (!mounted) return;
      setState(() => _perfil = _perfil?.conRelacion(nueva));
      if (aviso != null) _aviso(aviso);
      // un perfil privado se abre al hacerse amigos: se vuelve a leer
      if (nueva == Relacion.amigo) _cargar(silencioso: true);
    } catch (e) {
      if (mounted) _aviso(Social.error(e));
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Future<void> _escribir() async {
    final p = _perfil;
    final s = Caudal.leer(context);
    final sesion = s.cuenta.sesion;
    if (p == null || sesion == null) return;
    try {
      final id = await Chat(sesion).abrir(p.id);
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => ConversacionPagina(
              chat: ResumenChat(id: id, otro: p.id, usuario: p.usuario, nombre: p.nombre,
                  ultimo: DateTime.now(), fotoUrl: p.fotoUrl))));
    } catch (e) {
      if (mounted) _aviso(Social.error(e));
    }
  }

  Future<void> _like() async {
    final p = _perfil;
    final social = _social;
    if (p == null || social == null || _likeOcupado || !p.sePuedeDarLike) return;
    _likeOcupado = true;
    final di = !p.diLike;
    // se marca al instante; si falla, vuelve a como estaba
    setState(() => _perfil = p.conLike(di, (p.likes + (di ? 1 : -1)).clamp(0, 1 << 30)));
    try {
      final total = di ? await social.darLike(p.id) : await social.quitarLike(p.id);
      if (mounted) setState(() => _perfil = _perfil?.conLike(di, total));
    } catch (e) {
      if (mounted) {
        setState(() => _perfil = p);
        _aviso(Social.error(e));
      }
    } finally {
      _likeOcupado = false;
    }
  }

  Future<void> _bloquear() async {
    final p = _perfil;
    final social = _social;
    if (p == null || social == null) return;
    final si = await confirmar(context, '¿Bloquear a ${p.visible}?',
        'No podrán verse los perfiles, escribirse ni ver la música del otro. Puedes desbloquearlo cuando quieras desde Amigos.',
        si: 'Bloquear');
    if (!si) return;
    try {
      await social.bloquear(p.id);
      if (!mounted) return;
      _aviso('Bloqueaste a ${p.visible}.');
      Navigator.of(context).pop();
    } catch (e) {
      if (mounted) _aviso(Social.error(e));
    }
  }

  Future<void> _quitarAmigo() async {
    final p = _perfil;
    final social = _social;
    if (p == null || social == null) return;
    final si = await confirmar(context, '¿Quitar a ${p.visible} de tus amigos?',
        'Dejarán de ser amigos y no podrán escribirse hasta enviar otra solicitud.', si: 'Quitar');
    if (!si) return;
    await _hacer(() async {
      await social.quitarAmigo(p.id);
      return Relacion.ninguna;
    }, 'Ya no son amigos.');
    if (mounted) _cargar(silencioso: true);
  }

  Future<void> _editar() async {
    final cambio = await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => const PerfilEditarPagina()));
    if (cambio == true && mounted) {
      _marcaFoto = DateTime.now().millisecondsSinceEpoch;
      _cargar(silencioso: true);
    }
  }

  Future<void> _reportar() async {
    final p = _perfil;
    final sesion = _social?.sesion;
    if (p == null) return;
    if (sesion == null) {
      _aviso(textoSinConexion(context));
      return;
    }
    final motivo = await elegirMotivoReporte(context, p.visible);
    if (motivo == null || !mounted) return;
    try {
      final r = await sesion.rpc('reportar_perfil', {'p_usuario': p.usuario, 'p_motivo': motivo});
      _aviso(r is String && r.trim().isNotEmpty ? r : 'Gracias por avisar. El equipo de Caudal revisará este perfil.');
    } catch (e) {
      _aviso(e is ErrorNube && e.mensaje.contains('respondió un error (4')
          ? 'Todavía no se pueden reportar perfiles. Prueba más tarde.'
          : Social.error(e));
    }
  }

  void _compartir() {
    final p = _perfil;
    if (p != null) compartirPerfil(context, p, social: _ps);
  }

  void _abrirSeguidores(int pestana) {
    final p = _perfil;
    final seg = _seg;
    if (p == null || seg == null) return;
    Navigator.of(context)
        .push(MaterialPageRoute<void>(
            builder: (_) => SeguidoresPagina(
                usuario: seg.usuario, nombre: p.visible, propio: p.esMio, inicial: pestana, api: seg.api)))
        // al volver, los números pueden haber cambiado (seguir de vuelta desde la lista)
        .then((_) => seg.cargar());
  }

  Future<void> _alternarSeguir() async {
    final aviso = await _seg?.alternar();
    if (aviso != null && mounted) _aviso(aviso);
  }

  // ------------------------------------------------------------ pantalla

  /// La barra de arriba: transparente sobre la portada; con las pestañas ya fijas, sólida y con ellas dentro.
  PreferredSizeWidget _barraArriba(Perfil? p) {
    final fijas = _fijas && p != null && !p.privado;
    final color = p == null ? C.acento : colorConAnimo(colorDelPerfil(p.colorPerfil), p.privado && !p.esMio ? null : _ps?.animo);
    return AppBar(
      backgroundColor: fijas ? Color.alphaBlend(color.withValues(alpha: 0.05), C.fondo) : Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      shape: fijas ? Border(bottom: BorderSide(color: C.borde.withValues(alpha: 0.6), width: 0.5)) : null,
      titleSpacing: 0,
      title: fijas
          ? _BarraPestanas(elegida: _pestana.clamp(0, 2), color: color, alElegir: _elegirPestana)
          : null,
      // con «volver» a la izquierda, un hueco igual a la derecha para que queden centradas
      actions: fijas && Navigator.of(context).canPop() ? const [SizedBox(width: 48)] : null,
    );
  }

  void _elegirPestana(int i) {
    if (i == _pestana) return;
    Haptico.seleccion();
    setState(() => _pestana = i);
  }

  @override
  Widget build(BuildContext context) {
    final p = _perfil;
    return Scaffold(
      extendBodyBehindAppBar: true,
      // solo «volver»: compartir, bloquear y reportar viven en la fila de acciones del perfil
      // al bajar, las pestañas suben a esta barra (junto a «volver») y la barra toma fondo
      appBar: _barraArriba(p),
      body: _cargando && p == null
          ? const Center(child: CircularProgressIndicator())
          : _error != null && p == null
              ? SafeArea(child: errorAmable(_error!, _cargar))
              : _noExiste
                  ? SafeArea(
                      child: Vacio(
                        icono: Icons.person_search_rounded,
                        titulo: 'No encontramos este perfil',
                        texto: 'Puede que la persona haya cambiado de usuario o que ya no esté disponible.',
                        alAccion: () => Navigator.of(context).maybePop(),
                        textoAccion: 'Volver',
                        iconoAccion: Icons.arrow_back_rounded,
                      ),
                    )
                  : RefreshIndicator(
                      edgeOffset: 90,
                      onRefresh: () {
                        // lo que suenan los amigos se pide como mucho cada 45 s (la misma lista que el chat)
                        EscuchandoAmigos.i.refrescar(Caudal.leer(context).cuenta.sesion);
                        _seg?.cargar();
                        return _cargar(silencioso: true);
                      },
                      // la portada bloqueada (sin ser donador) va al final de «Música»: se reordena si cambia
                      child: ListenableBuilder(listenable: Premium.i, builder: (context, _) => _contenido(p!, p.esMio)),
                    ),
    );
  }

  Widget _contenido(Perfil p, bool propio) {
    final ps = p.privado && !p.esMio ? null : _ps;
    // el ánimo tiñe suavemente el perfil
    final color = colorConAnimo(colorDelPerfil(p.colorPerfil), ps?.animo);
    final s = Caudal.of(context);
    final cumple = (ps?.cumpleHoy ?? false) || Cumpleanos.i.esDe(p.id);
    final visible = !p.privado || p.esMio;
    final amigo = p.relacion == Relacion.amigo;
    // Arriba, quién es (como Instagram / Spotify): cabecera → cuánto mueve → qué puedo hacer → qué suena
    // ahora → sus historias. Debajo, tres pestañas fijas al bajar: Música, Actividad y Mural. Un perfil
    // privado ajeno no tiene pestañas: solo el aviso.
    final cabecera = <Widget>[
      _Cabecera(
        perfil: p,
        color: color,
        marca: _marcaFoto,
        social: ps,
        seguimiento: _seg,
        cumple: cumple,
        marcoTemporada: p.privado && !p.esMio ? null : _temporada?.marco,
        alNota: ps == null ? null : _tocarNota,
        alAnimo: propio && ps != null ? _editarAnimo : null,
      ),
      _Centrado(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.l, Esp.lado, 0),
          child: _seg == null
              ? CifrasPerfil(amigos: ps?.amigos, meGusta: p.privado ? null : p.likes)
              : ListenableBuilder(
                  listenable: _seg!,
                  builder: (context, _) {
                    final d = _seg!.dato;
                    return CifrasPerfil(
                      seguidores: d?.seguidores,
                      seguidos: d?.seguidos,
                      amigos: ps?.amigos,
                      meGusta: p.privado ? null : p.likes,
                      alSeguidores: d == null ? null : () => _abrirSeguidores(0),
                      alSeguidos: d == null ? null : () => _abrirSeguidores(1),
                    );
                  },
                ),
        ),
      ),
      _Centrado(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.l, Esp.lado, 0),
          child: _acciones(p, propio),
        ),
      ),
      // lo que suena ahora (solo entre amigos y si la persona lo muestra: lo decide el servidor)
      if (!propio && amigo)
        TarjetaEscuchandoAhora(key: ValueKey('escuchando_${p.id}'), otro: p.id, nombre: p.visible, color: color),
      // historias destacadas: en el mío y en el de cualquiera que pueda ver (el servidor decide: donadores,
      // perfiles públicos de mayores o amigos, sin bloqueos)
      if (visible)
        Padding(
          padding: const EdgeInsets.only(top: Esp.s),
          child: FilaDestacadas(key: ValueKey('destacadas_${p.usuario}'), usuario: p.usuario, propio: propio, color: color),
        ),
      // portada de donadores (canción del momento, letra y mascota): va arriba, es la carta de presentación.
      // La ve la propia persona y sus amigos (si no hay nada, no ocupa lugar)
      // En el mío, sin ser donador es solo una invitación bloqueada: esa va al final de «Música».
      if (visible && (!propio || Premium.i.activo))
        PortadaDePerfil(usuario: p.usuario, propia: propio, esAmiga: amigo, color: color, social: _social),
      if (propio && !p.privado && !p.publico)
        _AvisoPropio(
          icono: Icons.lock_outline_rounded,
          texto: 'Tu perfil es privado: solo lo ven tus amigos. Puedes hacerlo público desde «Editar perfil».',
        ),
      if (p.privado) _Privado(perfil: p, color: color),
    ];

    final musica = <Widget>[
      // canción de fondo de donadores (va antes de la presentación: si la hay, la presentación no suena sola)
      if (visible)
        CancionDePerfil(
            key: ValueKey('cancion_perfil_${p.usuario}'), usuario: p.usuario, color: color, propio: propio, nombre: p.visible),
      if (ps != null)
        // la presentación solo suena sola en perfiles de donadores (ps.suenaSola lo dice el servidor); en los
        // demás queda como un botón discreto para escucharla
        FranjaPresentacion(
          key: ValueKey('presentacion_${p.usuario}_${ps.presentacion?.cancion.videoId ?? ''}'),
          presentacion: ps.presentacion,
          usuario: p.usuario,
          color: color,
          api: _api,
          propia: propio,
          sonarSola: presentacionSuenaSola(ps, propio: propio),
          textoInvitacion: ps.duenoPremium
              ? 'Elige un fragmento que suene cuando alguien abra tu perfil.'
              : 'Elige una canción para tu perfil. Quien lo visite podrá escucharla con un toque.',
          alEditar: propio ? _editarPresentacion : null,
        ),
      // la vitrina musical: hasta 3 listas o canciones fijas
      if (ps != null)
        VitrinaMusical(
          piezas: ps.vitrina,
          color: color,
          propia: propio,
          alEditar: propio ? _editarVitrina : null,
          alAbrir: (x) => abrirPiezaVitrina(context, x, propia: propio, social: _social),
        ),
      if (p.topArtistas.isNotEmpty || p.topCanciones.isNotEmpty) _TopDelMes(perfil: p, propio: propio),
      if (propio && !p.mostrarTop)
        _AvisoPropio(
          icono: Icons.visibility_off_outlined,
          texto: 'Tus estadísticas están ocultas para los demás. Solo tú ves esta parte.',
        ),
      if (p.cancionFav != null) _CancionFavorita(cancion: p.cancionFav!, color: color, propio: propio),
      if (p.artistaFav.isNotEmpty) _ArtistaFavorito(nombre: p.artistaFav, color: color, propio: propio),
      SeccionListasPerfil(usuario: p.usuario, propio: propio, social: _social),
      _Seccion(
        titulo: p.esMio ? 'Mi música subida' : 'Su música subida',
        detalle: p.numSubidas > 0 ? '${p.numSubidas}' : null,
        hijo: p.subidas.isEmpty
            ? Padding(
                padding: const EdgeInsets.symmetric(horizontal: Esp.lado, vertical: 6),
                child: Text(
                  propio
                      ? 'Aún no subiste canciones. Con «Subir música» tu música sonará para toda la comunidad.'
                      : 'Todavía no subió canciones.',
                  style: estiloSecundario,
                ),
              )
            : Column(children: [
                for (final x in p.subidas)
                  ListenableBuilder(
                    listenable: s.reproductor,
                    builder: (context, _) => FilaSubida(
                      subida: x,
                      mostrarAutor: false,
                      sonando: suenaSubida(s, x),
                      alReproducir: () {
                        final cola = propio ? p.subidas : p.subidas.where((e) => e.publicada).toList();
                        reproducirSubida(context, _social, cola, cola.indexWhere((e) => e.id == x.id));
                      },
                      alReportar: propio ? null : () => reportarSubidaDialogo(context, _social, x),
                      alBorrar: propio
                          ? () async {
                              if (await borrarSubidaDialogo(context, _social, x)) _cargar(silencioso: true);
                            }
                          : null,
                    ),
                  ),
              ]),
      ),
      // la portada bloqueada (mi perfil sin ser donador), al final y sin estorbar arriba
      if (visible && propio && !Premium.i.activo)
        PortadaDePerfil(usuario: p.usuario, propia: propio, esAmiga: amigo, color: color, social: _social),
    ];

    final actividad = <Widget>[
      if (ps != null && propio && ps.pasos != null)
        ProgresoPerfil(
          pasos: ps.pasos!,
          completo: ps.completo,
          alPaso: _alPaso,
          usandoAro: ps.usarAroCompleto,
          alCambiarAro: (v) => _conApi((api) async => _guardado(await api.guardar({'usar_aro_completo': v}))),
        ),
      if (ps != null && propio && _actividad != null)
        TarjetaVisitas(actividad: _actividad!, color: color, alPulsar: () => verVisitas(context, _actividad!)),
      if (ps != null && propio) BotonAdnMusical(color: color),
      // «Su música esta semana» (supabase/estadisticas_perfil.sql): el servidor decide quién la ve
      SeccionEstadisticasPerfil(key: ValueKey('estadisticas_${p.usuario}'), usuario: p.usuario, propio: propio, color: color),
      // entre amigos, la compatibilidad musical con su porqué; con el resto, la afinidad de siempre
      if (!propio && amigo)
        TarjetaCompatibilidad(
          key: ValueKey('compat_${p.id}'),
          otro: p.id,
          nombre: p.visible,
          color: color,
          respaldo: p.afinidad == null ? null : _Afinidad(valor: p.afinidad!, nombre: p.visible, color: color),
        )
      else if (!propio && p.afinidad != null)
        _Afinidad(valor: p.afinidad!, nombre: p.visible, color: color),
      // «Lo que los dos aman» y «Escuchar nuestra mezcla» (respeta perfil privado y estadísticas ocultas)
      if (!propio) LoQueLosDosAman(key: ValueKey('en_comun_${p.id}'), otro: p.id, nombre: p.visible, color: color),
      // insignias de temporada (y en el mío, la temporada activa con su marco)
      SeccionTemporadas(propio: propio, datos: _temporada),
      // vitrina de logros: los que la persona eligió lucir (en el propio, con sus logros del dispositivo)
      VitrinaLogros(
        usuario: p.usuario,
        propio: propio,
        sesion: s.cuenta.sesion,
        logros: propio ? VigiaLogros.vigente?.logros : null,
        alCambiarVitrina: propio ? VigiaLogros.vigente?.pronto : null,
      ),
      if (p.insignias.isNotEmpty)
        _Seccion(titulo: 'Insignias', hijo: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Esp.lado),
          child: Wrap(spacing: 8, runSpacing: 8, children: [for (final i in p.insignias) ChipInsignia(insignia: i)]),
        )),
      if (ps != null && !propio && cumple && ps.puedoEscribirMural) BotonCumple(nombre: p.visible, alPulsar: _dedicarCumple),
    ];

    final mural = <Widget>[
      if (ps != null)
        SeccionMural(
          key: ValueKey('mural_${p.usuario}'),
          usuario: p.usuario,
          nombre: p.visible,
          propio: propio,
          color: color,
          api: _api,
          recargar: _recargarMural,
          alCambiarAbierto: propio
              ? (abierto) => _conApi((api) async {
                    _guardado(await api.guardar({'mural_abierto': abierto}));
                    if (mounted) _aviso(abierto ? 'Tu mural está abierto.' : 'Cerraste tu mural.');
                  })
              : null,
        )
      else
        _MuralSinDatos(cargando: !_socialListo),
    ];

    final grupos = [musica, actividad, mural];
    final pestana = _pestana.clamp(0, grupos.length - 1);

    final lista = CustomScrollView(
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        SliverList.list(children: [
          // la cabecera, las cifras y los botones llegan juntos (sin escalonar): son lo primero que se lee
          for (final (i, w) in cabecera.indexed) i < 3 ? w : Entrada(indice: i - 2, child: _Centrado(child: w)),
        ]),
        if (!p.privado) ...[
          const SliverToBoxAdapter(child: SizedBox(height: Esp.xl)),
          SliverToBoxAdapter(
            child: _BarraPestanas(
                key: _clavePestanas, elegida: pestana, color: color, alElegir: _elegirPestana),
          ),
          SliverList.list(children: [
            for (final (i, w) in grupos[pestana].indexed)
              _Aparecer(key: ValueKey('pestana_${pestana}_$i'), child: _Centrado(child: w)),
          ]),
        ],
        const SliverToBoxAdapter(child: SizedBox(height: 120)),
      ],
    );
    final animo = ps?.animo;
    return Stack(children: [
      if (animo != null)
      // un resplandor suave del color del ánimo detrás de todo
      Positioned.fill(
        child: IgnorePointer(
          child: AnimatedContainer(
            duration: Mov.color,
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0, -0.35),
                radius: 1.1,
                colors: [animo.tono.withValues(alpha: 0.12), Colors.transparent],
              ),
            ),
          ),
        ),
      ),
      NotificationListener<ScrollMetricsNotification>(
        onNotification: (_) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _alDesplazar();
          });
          return false;
        },
        child: NotificationListener<ScrollUpdateNotification>(
          onNotification: (_) {
            _alDesplazar();
            return false;
          },
          child: lista,
        ),
      ),
    ]);
  }

  Widget _acciones(Perfil p, bool propio) {
    if (propio) {
      return AccionesPerfil.propio(alEditar: _editar, alCompartir: _compartir);
    }
    final seg = _seg;
    Widget fila(Seguimiento? d, bool segOcupado) => AccionesPerfil(
          relacion: p.relacion,
          amistadOcupada: _ocupado,
          alAmistad: _amistad,
          alEscribir: _escribir,
          seguir: d == null || !d.mostrarBoton
              ? null
              : (sigo: d.loSigo, meSigue: d.meSigue, ocupado: segOcupado, alPulsar: _alternarSeguir),
          meGusta: p.sePuedeDarLike ? (di: p.diLike, total: p.likes, alPulsar: _like) : null,
          menu: [
            if (!p.privado) (icono: Icons.ios_share_rounded, texto: 'Compartir perfil', peligro: false, accion: _compartir),
            if (p.relacion == Relacion.amigo)
              (icono: Icons.person_remove_alt_1_rounded, texto: 'Quitar de amigos', peligro: false, accion: _quitarAmigo),
            (icono: Icons.outlined_flag_rounded, texto: 'Reportar perfil', peligro: false, accion: _reportar),
            (icono: Icons.block_rounded, texto: 'Bloquear', peligro: true, accion: _bloquear),
          ],
        );
    if (seg == null) return fila(null, false);
    return ListenableBuilder(listenable: seg, builder: (context, _) => fila(seg.dato, seg.ocupado));
  }
}

/// ¿Suena sola la presentación de este perfil al abrirlo? Solo si el servidor dice que su dueño tiene
/// beneficios de donador (`suena_sola`, supabase/perfil_v2.sql) y no es el mío. El ajuste del visitante y
/// «no si ya suena algo» los mira después la franja.
bool presentacionSuenaSola(PerfilSocial ps, {required bool propio}) => !propio && ps.suenaSola && ps.presentacion != null;

// ============================================================ piezas

/// En pantallas anchas (tablet, escritorio, web) el perfil no se estira: una columna cómoda al centro.
class _Centrado extends StatelessWidget {
  const _Centrado({required this.child});
  final Widget child;

  static const ancho = 640.0;

  @override
  Widget build(BuildContext context) =>
      Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: ancho), child: child));
}

class _Cabecera extends StatelessWidget {
  const _Cabecera({required this.perfil, required this.color, this.marca, this.social, this.seguimiento,
      this.cumple = false, this.alNota, this.alAnimo, this.marcoTemporada});
  final Perfil perfil;
  final Color color;
  final Object? marca;

  /// Lo social para todos (nota, ánimo, racha, aro). Nulo mientras carga o si no se puede ver.
  final PerfilSocial? social;
  final SeguimientoControl? seguimiento;
  final bool cumple;

  /// El marco de temporada de otra persona (el mío sale de [Temporadas]).
  final String? marcoTemporada;
  final VoidCallback? alNota;
  final VoidCallback? alAnimo;

  /// Cuánto baja la foto por debajo de la portada.
  static const _bajaFoto = 52.0;

  @override
  Widget build(BuildContext context) {
    final p = perfil;
    final arriba = MediaQuery.paddingOf(context).top;
    final ancho = MediaQuery.sizeOf(context).width;
    // la portada en proporción de banner; en pantallas anchas, un poco más alta pero sin pasarse
    final alto = (ancho / 2.6).clamp(140.0, 230.0) + arriba;
    final desde = p.creado == null ? '' : 'En Caudal desde ${_mes(p.creado!)}';
    final racha = social?.racha;
    final verRacha = racha != null && (racha.actual > 0 || p.esMio);
    final verAnimo = social != null && (social!.animo != null || alAnimo != null);
    final distinciones = InsigniaDonadorPerfil.sinTitulosDonador(p.titulos);
    return Column(children: [
      // la portada a todo el ancho; la foto se solapa con su borde.
      // La foto baja 52 px por debajo de la portada: esos 52 px son parte del Stack (y no un desborde)
      // para que los toques lleguen a la foto y al «+» de las historias. Fuera de los límites de un
      // Stack, Flutter no entrega los toques aunque se dibuje (Clip.none).
      Stack(clipBehavior: Clip.none, alignment: Alignment.bottomCenter, children: [
        Padding(
          padding: const EdgeInsets.only(bottom: _bajaFoto),
          child: FondoBanner(color: color, bannerUrl: p.bannerUrl, marca: marca, alto: alto, velo: 0.5, animarGif: true),
        ),
        // el fondo animado de donador (si no tiene, no ocupa nada y se ve la portada de siempre)
        Positioned(
          left: 0,
          top: 0,
          right: 0,
          bottom: _bajaFoto,
          child: FondoPerfilDonador(usuario: p.usuario, color: color, esMio: p.esMio, velo: 0.5),
        ),
        // el día de su cumpleaños: confeti y globos
        if (cumple) const Positioned(left: 0, top: 0, right: 0, bottom: _bajaFoto, child: FiestaCumple()),
        // en temporada, una decoración suave (la del marco que lleva, o la de la fecha)
        Positioned(
          left: 0,
          top: 0,
          right: 0,
          bottom: _bajaFoto,
          child: ListenableBuilder(
            listenable: Temporadas.i,
            builder: (context, _) {
              final deco = (p.esMio ? Temporadas.i.marcoMio : marcoTemporada) ?? Temporadas.i.principal?.id;
              return deco == null || cumple
                  ? const SizedBox.shrink()
                  : IgnorePointer(child: DecoracionTemporada(key: ValueKey(deco), temporada: deco));
            },
          ),
        ),
        // una transición suave de la portada al fondo de la página (sin corte duro bajo la foto)
        Positioned(
          left: 0,
          right: 0,
          bottom: _bajaFoto,
          height: 64,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [C.fondoVivo.withValues(alpha: 0), C.fondoVivo],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          bottom: 0,
          // las historias musicales: aro de color si hay sin ver (un toque las abre) y, en el mío, el «+»
          child: HistoriasEnAvatar(
            usuario: p.usuario,
            propio: p.esMio,
            puedeResponder: p.relacion == Relacion.amigo,
            radio: 65,
            child: Hero(
              tag: 'avatar_${p.id}',
              child: ListenableBuilder(
                listenable: Listenable.merge([Premium.i, Temporadas.i]),
                builder: (context, _) {
                  // el marco de temporada, si la persona lo eligió y su temporada está activa, va en lugar
                  // del de donador y del Aro Caudal (que vuelven solos al terminar la temporada)
                  final temporada = p.esMio ? Temporadas.i.marcoMio : marcoTemporada;
                  // lo mío sale del teléfono (se ve al instante al personalizar); lo de otros, del servidor
                  final marco = temporada != null ? Cosmeticos.ninguno : p.esMio ? Premium.i.marcoEfectivo : p.marco;
                  // el Aro Caudal (perfil completo) solo cuando no lleva un marco de donador
                  final aro = temporada == null && (social?.aro ?? false) && !AvatarMarco.tiene(marco);
                  final foto = Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: C.fondo,
                      boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.35), blurRadius: 18, offset: const Offset(0, 6))],
                    ),
                    child: AvatarPerfil(
                        nombre: p.visible, fotoUrl: p.fotoUrl, color: color, radio: 54, marca: marca,
                        marco: marco, animar: true, userId: p.id),
                  );
                  if (temporada != null) return MarcoTemporada(temporada: temporada, radio: 58, child: foto);
                  return aro ? AroCaudal(radio: 58, child: foto) : foto;
                },
              ),
            ),
          ),
        ),
        // la nota: una burbuja sobre la foto (en el mío, sin nota, la invitación a publicar una)
        if (social != null && (social!.nota != null || p.esMio))
          Positioned(
            bottom: 70 + _bajaFoto,
            left: 0,
            right: 0,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.only(left: 86),
                child: BurbujaNota(
                    nota: social!.nota,
                    invitar: p.esMio,
                    alPulsar: alNota,
                    color: color,
                    ancho: 150,
                    // la nota del perfil no trae su autor: la fuente de donador se busca por este usuario
                    usuario: p.usuario,
                    alEtiqueta: (u) => abrirPerfil(context, u)),
              ),
            ),
          ),
      ]),
      _Centrado(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.m, Esp.lado, 0),
          child: Column(children: [
            Semantics(
              header: true,
              child: ListenableBuilder(
                listenable: Premium.i,
                builder: (context, _) => NombreConColor(
                  p.visible,
                  usuario: p.usuario,
                  esMio: p.esMio,
                  efecto: p.esMio ? Premium.i.efectoNombreEfectivo : p.efectoNombre,
                  estilo: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: -0.4, height: 1.15),
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  animar: true,
                  fuente: true,
                ),
              ),
            ),
            const SizedBox(height: 4),
            // @usuario y, en el ajeno, la relación (amigos / te sigue) en una sola línea
            _LineaUsuario(perfil: p, seguimiento: seguimiento),
            // «Donador #12» / «Fundador» (beneficio de donador)
            InsigniaDonadorPerfil(usuario: p.usuario, titulos: p.titulos, esMio: p.esMio, color: color),
            if (verAnimo || verRacha || distinciones.isNotEmpty || p.fundador || p.esArtista) ...[
              const SizedBox(height: 10),
              Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, runSpacing: 8, children: [
                if (verAnimo) ChipAnimo(animo: social!.animo, propio: alAnimo != null, alPulsar: alAnimo),
                if (verRacha) LlamaRacha(racha: racha),
                if (distinciones.isNotEmpty || p.fundador || p.esArtista)
                  DistincionesPerfil(titulos: distinciones, fundador: p.fundador, numero: p.numero, artista: p.esArtista),
              ]),
            ],
            RachaMomentoPerfil(usuario: p.usuario),
            if (p.frase.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text('“${p.frase}”',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 15, fontStyle: FontStyle.italic, color: Color.lerp(color, C.texto, 0.75), height: 1.35)),
            ],
            if (p.bio.isNotEmpty) ...[
              const SizedBox(height: 10),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Text(p.bio, textAlign: TextAlign.center, style: const TextStyle(fontSize: 14.5, color: C.texto, height: 1.45)),
              ),
            ],
            // sus redes (supabase/redes_perfil.sql): el servidor decide quién las ve; se recargan al editar
            if (!p.privado || p.esMio)
              Builder(builder: (context) {
                final sesion = socialDe(context)?.sesion;
                return RedesDePerfil(
                  key: ValueKey('redes-${p.usuario}-$marca'),
                  usuario: p.usuario,
                  api: sesion == null ? null : RedesPerfilApi.de(sesion),
                );
              }),
            if (p.generos.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(alignment: WrapAlignment.center, spacing: 6, runSpacing: 6, children: [
                for (final g in p.generos)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(g,
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color.lerp(color, C.texto, 0.6))),
                  ),
              ]),
            ],
            if (desde.isNotEmpty) ...[const SizedBox(height: 10), Text(desde, style: estiloDetalle)],
          ]),
        ),
      ),
    ]);
  }

  static String _mes(DateTime t) {
    const m = ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre',
      'octubre', 'noviembre', 'diciembre'];
    return '${m[t.month - 1]} de ${t.year}';
  }
}

/// «@usuario · Amigos · Te sigue»: quién es y qué relación hay, sin botones.
class _LineaUsuario extends StatelessWidget {
  const _LineaUsuario({required this.perfil, this.seguimiento});
  final Perfil perfil;
  final SeguimientoControl? seguimiento;

  @override
  Widget build(BuildContext context) {
    final seg = seguimiento;
    Widget linea(bool meSigue) {
      final p = perfil;
      final marcas = <String>[
        if (!p.esMio && p.relacion == Relacion.amigo) 'Amigos',
        if (!p.esMio && meSigue) 'Te sigue',
      ];
      return Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 6,
        runSpacing: 4,
        children: [
          Text('@${p.usuario}', style: const TextStyle(fontSize: 14, color: C.texto2, fontWeight: FontWeight.w500)),
          for (final m in marcas)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(color: C.superficie3, borderRadius: BorderRadius.circular(6)),
              child: Text(m, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: C.texto2)),
            ),
        ],
      );
    }

    if (seg == null) return linea(false);
    return ListenableBuilder(listenable: seg, builder: (context, _) => linea(seg.dato?.meSigue ?? false));
  }
}

// ============================================================ cifras y acciones

/// La fila de cifras: seguidores · siguiendo · amigos · me gusta. Cada una solo si se sabe (con una base
/// vieja, la que falte no sale); seguidores y siguiendo abren su lista.
class CifrasPerfil extends StatelessWidget {
  const CifrasPerfil({super.key, this.seguidores, this.seguidos, this.amigos, this.meGusta, this.alSeguidores,
      this.alSeguidos});

  final int? seguidores, seguidos, amigos, meGusta;
  final VoidCallback? alSeguidores, alSeguidos;

  @override
  Widget build(BuildContext context) {
    final cifras = <Widget>[
      if (seguidores != null)
        _Cifra(valor: seguidores!, etiqueta: seguidores == 1 ? 'seguidor' : 'seguidores', alPulsar: alSeguidores),
      if (seguidos != null) _Cifra(valor: seguidos!, etiqueta: 'siguiendo', alPulsar: alSeguidos),
      if (amigos != null) _Cifra(valor: amigos!, etiqueta: amigos == 1 ? 'amigo' : 'amigos'),
      if (meGusta != null) _Cifra(valor: meGusta!, etiqueta: 'me gusta'),
    ];
    if (cifras.isEmpty) return const SizedBox(height: 4);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: Row(children: [for (final c in cifras) Expanded(child: c)]),
    );
  }
}

class _Cifra extends StatelessWidget {
  const _Cifra({required this.valor, required this.etiqueta, this.alPulsar});
  final int valor;
  final String etiqueta;
  final VoidCallback? alPulsar;

  @override
  Widget build(BuildContext context) {
    final contenido = Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        AnimatedSwitcher(
          duration: Mov.normal,
          child: Text(numeroCorto(valor),
              key: ValueKey(valor),
              maxLines: 1,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: C.texto, height: 1.2,
                  fontFeatures: [FontFeature.tabularFigures()])),
        ),
        const SizedBox(height: 2),
        Text(etiqueta,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12.5, color: C.texto2, fontWeight: FontWeight.w500)),
      ]),
    );
    return Semantics(
      button: alPulsar != null,
      label: '$valor $etiqueta${alPulsar != null ? '. Ver la lista' : ''}',
      excludeSemantics: true,
      child: alPulsar == null
          ? contenido
          : InkWell(borderRadius: BorderRadius.circular(12), onTap: alPulsar, child: contenido),
    );
  }
}

/// Una opción del menú «⋯».
typedef OpcionMenuPerfil = ({IconData icono, String texto, bool peligro, VoidCallback accion});

/// La fila de botones del perfil. En el ajeno: amistad (Agregar / Enviada / Aceptar / Mensaje), Seguir,
/// Me gusta con su número y «⋯». En el mío: Editar perfil y Compartir. Un solo botón lleno (lo principal);
/// el resto, tonales. En pantallas estrechas los textos se acortan y los iconos se quitan.
class AccionesPerfil extends StatelessWidget {
  const AccionesPerfil({
    super.key,
    required this.relacion,
    required this.alAmistad,
    this.alEscribir,
    this.amistadOcupada = false,
    this.seguir,
    this.meGusta,
    this.menu = const [],
  })  : alEditar = null,
        alCompartir = null;

  const AccionesPerfil.propio({super.key, required VoidCallback this.alEditar, required VoidCallback this.alCompartir})
      : relacion = Relacion.yo,
        alAmistad = null,
        alEscribir = null,
        amistadOcupada = false,
        seguir = null,
        meGusta = null,
        menu = const [];

  final String relacion;
  final VoidCallback? alAmistad;

  /// Entre amigos el botón principal es «Mensaje».
  final VoidCallback? alEscribir;
  final bool amistadOcupada;
  final ({bool sigo, bool meSigue, bool ocupado, VoidCallback alPulsar})? seguir;
  final ({bool di, int total, VoidCallback alPulsar})? meGusta;
  final List<OpcionMenuPerfil> menu;
  final VoidCallback? alEditar, alCompartir;

  static const alto = 44.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, medidas) {
        final estrecho = medidas.maxWidth < 340;
        final Widget fila;
        if (relacion == Relacion.yo) {
          fila = Row(children: [
            Expanded(child: _Boton(texto: 'Editar perfil', icono: Icons.edit_rounded, alPulsar: alEditar, estrecho: estrecho)),
            const SizedBox(width: Esp.s),
            Expanded(child: _Boton(texto: 'Compartir', icono: Icons.ios_share_rounded, alPulsar: alCompartir, estrecho: estrecho)),
          ]);
        } else {
          final s = seguir;
          final g = meGusta;
          fila = Row(children: [
            Expanded(child: _amistad(estrecho)),
            if (s != null) ...[
              const SizedBox(width: Esp.s),
              Expanded(
                child: _Boton(
                  // «Te sigue» ya va junto al @usuario: el botón queda corto y del mismo tamaño que los demás
                  texto: s.sigo ? 'Siguiendo' : 'Seguir',
                  icono: s.sigo ? Icons.check_rounded : Icons.add_rounded,
                  alPulsar: s.ocupado
                      ? null
                      : () {
                          Haptico.seleccion();
                          s.alPulsar();
                        },
                  estrecho: estrecho,
                  semantica: s.sigo ? 'Siguiendo. Toca para dejar de seguir' : 'Seguir. Verás lo que comparte, sin ser amigos',
                ),
              ),
            ],
            if (g != null) ...[
              const SizedBox(width: Esp.s),
              _BotonMeGusta(di: g.di, total: g.total, alPulsar: g.alPulsar),
            ],
            if (menu.isNotEmpty) ...[
              const SizedBox(width: Esp.s),
              _BotonMenu(opciones: menu),
            ],
          ]);
        }
        return ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: fila);
      });

  Widget _amistad(bool estrecho) {
    if (relacion == Relacion.amigo) {
      return _Boton(texto: 'Mensaje', icono: Icons.chat_bubble_rounded, principal: true, alPulsar: alEscribir, estrecho: estrecho);
    }
    final (texto, icono, principal) = switch (relacion) {
      Relacion.enviada => ('Enviada', Icons.schedule_send_rounded, false),
      Relacion.recibida => ('Aceptar', Icons.how_to_reg_rounded, true),
      Relacion.bloqueado => ('Bloqueado', Icons.block_rounded, false),
      _ => ('Agregar', Icons.person_add_alt_1_rounded, true),
    };
    final ayuda = switch (relacion) {
      Relacion.enviada => 'Solicitud enviada. Toca para cancelarla',
      Relacion.recibida => 'Aceptar su solicitud de amistad',
      _ => 'Agregar a tus amigos',
    };
    return _Boton(
      texto: texto,
      icono: icono,
      principal: principal,
      ocupado: amistadOcupada,
      alPulsar: relacion == Relacion.bloqueado || amistadOcupada ? null : alAmistad,
      estrecho: estrecho,
      semantica: ayuda,
    );
  }
}

class _Boton extends StatelessWidget {
  const _Boton({required this.texto, required this.icono, required this.alPulsar, this.principal = false,
      this.ocupado = false, this.estrecho = false, this.semantica});
  final String texto;
  final IconData icono;
  final VoidCallback? alPulsar;
  final bool principal, ocupado, estrecho;
  final String? semantica;

  @override
  Widget build(BuildContext context) {
    final fondo = principal ? C.acento : C.superficie2;
    final frente = principal ? C.acentoTexto : C.texto;
    final contenido = AnimatedSwitcher(
      duration: Mov.rapido,
      child: ocupado
          ? SizedBox(key: const ValueKey('o'), width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: frente))
          : FittedBox(
              key: ValueKey(texto),
              fit: BoxFit.scaleDown,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (!estrecho) ...[Icon(icono, size: 18), const SizedBox(width: 6)],
                Text(texto, maxLines: 1),
              ]),
            ),
    );
    return Semantics(
      label: semantica,
      button: true,
      excludeSemantics: semantica != null,
      child: FilledButton(
        onPressed: ocupado ? () {} : alPulsar,
        style: FilledButton.styleFrom(
          backgroundColor: fondo,
          foregroundColor: frente,
          disabledBackgroundColor: fondo.withValues(alpha: 0.5),
          disabledForegroundColor: frente.withValues(alpha: 0.6),
          minimumSize: const Size(0, AccionesPerfil.alto),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: (Theme.of(context).textTheme.labelLarge ?? const TextStyle())
              .copyWith(fontSize: 14.5, fontWeight: FontWeight.w700, letterSpacing: 0.1),
          elevation: 0,
        ),
        child: contenido,
      ),
    );
  }
}

/// Me gusta al perfil: corazón y su número, en un botón tonal del mismo alto que los demás.
class _BotonMeGusta extends StatelessWidget {
  const _BotonMeGusta({required this.di, required this.total, required this.alPulsar});
  final bool di;
  final int total;
  final VoidCallback alPulsar;

  static const rosa = Color(0xFFFF5C8A);

  @override
  Widget build(BuildContext context) {
    final color = di ? rosa : C.texto;
    return Semantics(
      button: true,
      toggled: di,
      label: di ? 'Te gusta este perfil. Tiene $total me gusta. Toca para quitarlo' : 'Me gusta. Tiene $total',
      excludeSemantics: true,
      child: Material(
        color: di ? rosa.withValues(alpha: 0.14) : C.superficie2,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () {
            Haptico.seleccion();
            alPulsar();
          },
          child: ConstrainedBox(
            // con letra grande o cifras largas se encoge en vez de empujar la fila fuera de la pantalla
            constraints: const BoxConstraints(minHeight: AccionesPerfil.alto, minWidth: AccionesPerfil.alto, maxWidth: 104),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 11),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                TweenAnimationBuilder<double>(
                  key: ValueKey(di),
                  tween: Tween(begin: di ? 0.7 : 1.0, end: 1.0),
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutBack,
                  builder: (_, v, hijo) => Transform.scale(scale: v, child: hijo),
                  child: Icon(di ? Icons.favorite_rounded : Icons.favorite_border_rounded, size: 20, color: color),
                ),
                const SizedBox(width: 5),
                Text(numeroCorto(total), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: color)),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BotonMenu extends StatelessWidget {
  const _BotonMenu({required this.opciones});
  final List<OpcionMenuPerfil> opciones;

  @override
  Widget build(BuildContext context) => Material(
        color: C.superficie2,
        borderRadius: BorderRadius.circular(12),
        child: PopupMenuButton<int>(
          tooltip: 'Más opciones',
          color: C.superficie2,
          position: PopupMenuPosition.under,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          onSelected: (i) => opciones[i].accion(),
          itemBuilder: (_) => [
            for (final (i, o) in opciones.indexed)
              PopupMenuItem(
                value: i,
                child: Row(children: [
                  Icon(o.icono, size: 20, color: o.peligro ? C.error : C.texto2),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text(o.texto,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: o.peligro ? C.error : C.texto)),
                  ),
                ]),
              ),
          ],
          child: const SizedBox(
            width: AccionesPerfil.alto,
            height: AccionesPerfil.alto,
            child: Icon(Icons.more_horiz_rounded, color: C.texto),
          ),
        ),
      );
}

/// Pregunta por qué se reporta un perfil. Devuelve el motivo (null si se cancela).
Future<String?> elegirMotivoReporte(BuildContext context, String nombre) => showDialog<String>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => SimpleDialog(
        backgroundColor: C.superficie2,
        title: Text('¿Qué pasa con el perfil de $nombre?'),
        children: [
          for (final m in const [
            'Se hace pasar por otra persona',
            'Foto, nombre o descripción ofensivos',
            'Spam o publicidad',
            'Acoso o amenazas',
            'Otro motivo',
          ])
            SimpleDialogOption(onPressed: () => Navigator.pop(ctx, m), child: Text(m)),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar', style: TextStyle(color: C.texto3)),
          ),
        ],
      ),
    );

// ============================================================ escuchando ahora

/// «Escuchando ahora» en el perfil de un amigo: carátula, título, artista y un ecualizador sutil. Tocar la
/// tarjeta (o el botón) la reproduce; los auriculares abren «Escuchar juntos». Sale solo si suena algo y la
/// persona tiene encendido «Mostrar lo que escucho» (lo filtra el servidor: escuchando_amigos).
class TarjetaEscuchandoAhora extends StatefulWidget {
  const TarjetaEscuchandoAhora({super.key, required this.otro, required this.nombre, this.color, this.fuente});

  final String otro;
  final String nombre;
  final Color? color;

  /// Para pruebas: de dónde sale lo que suena (por defecto, la lista compartida con el chat).
  final EscuchandoAmigos? fuente;

  @override
  State<TarjetaEscuchandoAhora> createState() => _TarjetaEscuchandoAhoraState();
}

class _TarjetaEscuchandoAhoraState extends State<TarjetaEscuchandoAhora> {
  EscuchandoAmigos get _fuente => widget.fuente ?? EscuchandoAmigos.i;

  @override
  void initState() {
    super.initState();
    if (widget.fuente == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _fuente.refrescar(Caudal.leer(context).cuenta.sesion);
      });
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Map<String, Escuchando>>(
        valueListenable: _fuente,
        builder: (context, _, _) {
          final e = _fuente.de(widget.otro);
          return AnimatedSize(
            duration: Mov.normal,
            curve: Mov.curva,
            alignment: Alignment.topCenter,
            child: e == null ? const SizedBox(width: double.infinity) : _tarjeta(context, e),
          );
        },
      );

  Widget _tarjeta(BuildContext context, Escuchando e) {
    final color = widget.color ?? C.acento;
    final tono = Color.lerp(color, C.texto, 0.35)!;
    void reproducir() => Caudal.leer(context).reproducirPista(context, e.pista);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.l + 4, Esp.lado, 0),
      child: Semantics(
        button: true,
        label: '${widget.nombre} está escuchando ${e.titulo}${e.artista.isEmpty ? '' : ', de ${e.artista}'}. Toca para reproducirla',
        child: Material(
          color: Color.alphaBlend(color.withValues(alpha: 0.10), C.superficie),
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: reproducir,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Row(children: [
                Portada(url: '${e.pista['miniatura'] ?? ''}', lado: 56, radio: 10),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      ExcludeSemantics(child: BarrasSonando(color: tono, alto: 10)),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(e.sala != null ? 'Escuchando en una sala' : 'Escuchando ahora',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: tono, letterSpacing: 0.2)),
                      ),
                    ]),
                    const SizedBox(height: 3),
                    Text(e.titulo,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: C.texto, height: 1.2)),
                    if (e.artista.isNotEmpty)
                      Text(e.artista, maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
                  ]),
                ),
                IconButton(
                  tooltip: e.sala != null ? 'Unirme a su sala' : 'Escuchar juntos',
                  icon: const Icon(Icons.headphones_rounded, color: C.texto2),
                  onPressed: () => escucharConAmigo(context, e),
                ),
                IconButton.filled(
                  tooltip: 'Reproducir',
                  onPressed: reproducir,
                  style: IconButton.styleFrom(backgroundColor: color, foregroundColor: _textoSobre(color)),
                  icon: const Icon(Icons.play_arrow_rounded),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  static Color _textoSobre(Color c) => c.computeLuminance() > 0.45 ? const Color(0xFF111111) : Colors.white;
}

// ============================================================ secciones de abajo

/// Las tres pestañas del perfil (Música · Actividad · Mural): en su sitio bajo la cabecera y, al bajar,
/// dentro de la barra de arriba junto a «volver».
class _BarraPestanas extends StatelessWidget {
  const _BarraPestanas({super.key, required this.elegida, required this.color, required this.alElegir});

  static const nombres = ['Música', 'Actividad', 'Mural'];

  final int elegida;
  final Color color;
  final ValueChanged<int> alElegir;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: kToolbarHeight,
      child: _Centrado(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Esp.lado),
          child: LayoutBuilder(builder: (context, caja) {
            final cada = caja.maxWidth / nombres.length;
            return Stack(children: [
              Row(children: [
                for (final (i, n) in nombres.indexed)
                  Expanded(
                    child: Semantics(
                      button: true,
                      selected: i == elegida,
                      label: 'Pestaña $n',
                      excludeSemantics: true,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => alElegir(i),
                        child: SizedBox(
                          height: kToolbarHeight,
                          child: Center(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: AnimatedDefaultTextStyle(
                                duration: Mov.rapido,
                                style: (Theme.of(context).textTheme.titleSmall ?? const TextStyle()).copyWith(
                                  fontSize: 15,
                                  letterSpacing: -0.1,
                                  fontWeight: i == elegida ? FontWeight.w800 : FontWeight.w600,
                                  color: i == elegida ? C.texto : C.texto3,
                                ),
                                child: Text(n, key: ValueKey('pestana_$n')),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ]),
              // la rayita del color del perfil bajo la elegida
              AnimatedPositioned(
                duration: Mov.normal,
                curve: Mov.curva,
                left: cada * elegida + cada * 0.3,
                width: cada * 0.4,
                bottom: 6,
                height: 3,
                child: DecoratedBox(
                  decoration: BoxDecoration(color: Color.lerp(color, C.texto, 0.15), borderRadius: BorderRadius.circular(2)),
                ),
              ),
            ]);
          }),
        ),
      ),
    );
  }
}

/// Lo de una pestaña entra con un fundido corto al cambiar (sin animaciones, de golpe).
class _Aparecer extends StatefulWidget {
  const _Aparecer({super.key, required this.child});
  final Widget child;

  @override
  State<_Aparecer> createState() => _AparecerState();
}

class _AparecerState extends State<_Aparecer> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: Mov.normal, value: 0);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _c.value = 1;
    } else if (_c.value == 0 && !_c.isAnimating) {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FadeTransition(opacity: CurvedAnimation(parent: _c, curve: Mov.curva), child: widget.child);
}

/// La pestaña Mural cuando lo social no llegó (o aún está llegando).
class _MuralSinDatos extends StatelessWidget {
  const _MuralSinDatos({required this.cargando});
  final bool cargando;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.entreSecciones, Esp.lado, 0),
        child: cargando
            ? const Center(child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5)))
            : const Text('No pudimos cargar el mural. Desliza hacia abajo para volver a intentarlo.',
                textAlign: TextAlign.center, style: estiloSecundario),
      );
}

class _Seccion extends StatelessWidget {
  const _Seccion({required this.titulo, required this.hijo, this.detalle});
  final String titulo;
  final String? detalle;
  final Widget hijo;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: Esp.entreSecciones - 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Esp.lado, 0, Esp.lado, 10),
            child: Row(children: [
              Flexible(child: Text(titulo, style: estiloTituloSeccion)),
              if (detalle != null) ...[
                const SizedBox(width: 8),
                Text(detalle!, style: estiloSecundario),
              ],
            ]),
          ),
          hijo,
        ]),
      );
}

class _AvisoPropio extends StatelessWidget {
  const _AvisoPropio({required this.icono, required this.texto});
  final IconData icono;
  final String texto;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.m, Esp.lado, 0),
        child: Container(
          padding: const EdgeInsets.all(Esp.m),
          decoration: BoxDecoration(color: C.superficie, borderRadius: BorderRadius.circular(14), border: Border.all(color: C.borde)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icono, size: 19, color: C.texto2),
            const SizedBox(width: 10),
            Expanded(child: Text(texto, style: estiloSecundario)),
          ]),
        ),
      );
}

class _Privado extends StatelessWidget {
  const _Privado({required this.perfil, required this.color});
  final Perfil perfil;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final amistad = perfil.relacion == Relacion.enviada
        ? 'Ya le enviaste una solicitud. Cuando la acepte, podrás ver su perfil completo.'
        : perfil.relacion == Relacion.recibida
            ? 'Te envió una solicitud de amistad. Acéptala para ver su perfil completo.'
            : 'Solo sus amigos pueden ver su música, sus insignias y sus gustos. Envíale una solicitud para conocerle mejor.';
    return Padding(
      padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.xl, Esp.lado, 0),
      child: Container(
        padding: const EdgeInsets.all(Esp.xl),
        decoration: BoxDecoration(
          color: C.superficie,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: C.borde),
        ),
        child: Column(children: [
          Icon(Icons.lock_outline_rounded, size: 30, color: Color.lerp(color, C.texto, 0.3)),
          const SizedBox(height: 10),
          const Text('Este perfil es privado', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text(amistad, textAlign: TextAlign.center, style: estiloSecundario),
        ]),
      ),
    );
  }
}

class _Afinidad extends StatelessWidget {
  const _Afinidad({required this.valor, required this.nombre, required this.color});
  final int valor;
  final String nombre;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final v = valor.clamp(0, 100);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.m, Esp.lado, 0),
      child: Container(
        padding: const EdgeInsets.all(Esp.l),
        decoration: BoxDecoration(
          color: C.superficie,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: color.withValues(alpha: 0.3)),
        ),
        child: Row(children: [
          SizedBox(
            width: 58,
            height: 58,
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: v / 100),
              duration: const Duration(milliseconds: 900),
              curve: Mov.curva,
              builder: (_, t, _) => Stack(alignment: Alignment.center, children: [
                CircularProgressIndicator(value: t, strokeWidth: 5, color: color, backgroundColor: C.superficie3),
                Text('$v%', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900)),
              ]),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Coinciden en un $v %', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              const SizedBox(height: 2),
              Text('Tus gustos musicales y los de $nombre se parecen ${_frase(v)}.', style: estiloSecundario),
            ]),
          ),
        ]),
      ),
    );
  }

  static String _frase(int v) => v >= 75 ? 'muchísimo' : v >= 50 ? 'bastante' : v >= 25 ? 'un poco' : 'poco, ¡buena ocasión para descubrir algo nuevo!';
}

class _CancionFavorita extends StatelessWidget {
  const _CancionFavorita({required this.cancion, required this.color, this.propio = false});
  final CancionFav cancion;
  final Color color;
  final bool propio;

  @override
  Widget build(BuildContext context) {
    final s = Caudal.of(context);
    return _Seccion(
      titulo: propio ? 'Mi canción favorita' : 'Su canción favorita',
      hijo: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Esp.lado),
        child: Pulsable(
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: cancion.videoId.isEmpty ? null : () => s.reproducirPista(context, cancion.comoPista()),
            child: Container(
              padding: const EdgeInsets.all(Esp.m),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                gradient: LinearGradient(colors: [color.withValues(alpha: 0.28), C.superficie]),
                border: Border.all(color: color.withValues(alpha: 0.3)),
              ),
              child: Row(children: [
                Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: [BoxShadow(color: color.withValues(alpha: 0.4), blurRadius: 22)],
                  ),
                  child: Portada(url: cancion.miniatura, lado: 92, radio: 14),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(cancion.titulo, maxLines: 2, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, height: 1.2)),
                    const SizedBox(height: 3),
                    Text(cancion.artista, maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
                  ]),
                ),
                if (cancion.videoId.isNotEmpty) Icon(Icons.play_circle_fill_rounded, size: 40, color: color),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _ArtistaFavorito extends StatelessWidget {
  const _ArtistaFavorito({required this.nombre, required this.color, this.propio = false});
  final String nombre;
  final Color color;
  final bool propio;

  @override
  Widget build(BuildContext context) => _Seccion(
        titulo: propio ? 'Mi artista favorito' : 'Su artista favorito',
        hijo: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Esp.lado),
          child: Row(children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(shape: BoxShape.circle, color: color.withValues(alpha: 0.2)),
              child: Icon(Icons.mic_external_on_rounded, color: color, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(child: Text(nombre, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
          ]),
        ),
      );
}

class _TopDelMes extends StatelessWidget {
  const _TopDelMes({required this.perfil, required this.propio});
  final Perfil perfil;
  final bool propio;

  @override
  Widget build(BuildContext context) {
    final s = Caudal.of(context);
    return _Seccion(
      titulo: propio ? 'Lo que más escucho este mes' : 'Lo que más escucha este mes',
      hijo: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (perfil.topArtistas.isNotEmpty)
          SizedBox(
            height: 112,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: Esp.lado),
              itemCount: perfil.topArtistas.length,
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemBuilder: (_, i) {
                final a = perfil.topArtistas[i];
                return SizedBox(
                  width: 78,
                  child: Column(children: [
                    Stack(alignment: Alignment.bottomRight, children: [
                      Portada(url: a.portada, lado: 70, circulo: true, icono: Icons.person_rounded),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(color: C.acento, borderRadius: BorderRadius.circular(999)),
                        child: Text('${i + 1}', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: C.acentoTexto)),
                      ),
                    ]),
                    const SizedBox(height: 6),
                    Text(a.nombre, maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, height: 1.15)),
                  ]),
                );
              },
            ),
          ),
        for (final (i, c) in perfil.topCanciones.take(5).indexed)
          if ('${c['titulo'] ?? ''}'.isNotEmpty)
            FilaPista(
              pista: Chat.pistaJugable(c),
              numero: i + 1,
              alPulsar: () => s.reproducirPista(context, Chat.pistaJugable(c)),
            ),
      ]),
    );
  }
}
