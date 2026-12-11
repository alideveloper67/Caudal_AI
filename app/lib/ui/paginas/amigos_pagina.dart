import 'dart:async';

import 'package:flutter/material.dart';

import '../../nucleo/chat.dart';
import '../../nucleo/estadisticas_perfil.dart' show EstadisticasApi;
import '../../nucleo/nube.dart';
import '../../nucleo/seguidores.dart';
import '../../nucleo/social.dart';
import '../comunes.dart';
import '../compatibilidad_ui.dart' show escucharConAmigo;
import '../plataforma.dart';
import '../premium/marcos.dart';
import '../servicios.dart';
import '../tema.dart';
import 'chat_musical_ui.dart' show EscuchandoAmigos, LineaEscuchando;
import 'directorio_pagina.dart';
import 'estadisticas_perfil_ui.dart' show FilaAmigosEstaSemana;
import 'mensajes_pagina.dart';
import 'perfil_comun.dart';
import 'seguidores_ui.dart';

/// Las cuatro partes de Amigos, como en Instagram: tu lista, las solicitudes (recibidas y enviadas),
/// quién te sigue y a quién sigues.
enum SeccionAmigos { amigos, solicitudes, seguidores, seguidos }

/// Lo que saben las pantallas de amigos: amigos, solicitudes recibidas, enviadas, bloqueados y tus
/// contadores de seguidores. Se comparte entre la pestaña «Amigos» de Mensajes y [AmigosPagina]
/// para que los contadores y las listas siempre coincidan.
class ControladorAmigos extends ChangeNotifier {
  ControladorAmigos(this.social, {this.usuario = ''});
  final Social? social;

  /// Tu usuario (para pedir tus seguidores y seguidos). Vacío: esas partes piden conexión.
  final String usuario;

  List<Contacto>? amigos;
  List<Contacto> solicitudes = const [];
  List<Contacto> enviadas = const [];
  List<Contacto> bloqueados = const [];

  /// Tus números de seguidores y seguidos (null mientras llegan o si el servidor no los da).
  Seguimiento? seguimiento;
  Object? error;
  bool cargando = false;
  bool _cerrado = false;

  /// Solicitudes nuevas (para la insignia).
  int get nuevas => solicitudes.length;

  SeguidoresApi? get seguidoresApi {
    final s = social;
    return s == null ? null : SeguidoresApi(s.sesion);
  }

  Future<void> cargar() async {
    final s = social;
    if (s == null) {
      error = const SinConexion();
      _avisar();
      return;
    }
    cargando = true;
    unawaited(cargarSeguimiento());
    try {
      final r = await Future.wait([s.amigos(), s.solicitudes(), s.enviadas(), s.bloqueados()]);
      amigos = r[0];
      solicitudes = r[1];
      enviadas = r[2];
      bloqueados = r[3];
      error = null;
    } catch (e) {
      if (amigos == null) error = e;
    }
    cargando = false;
    _avisar();
  }

  /// Solo los contadores de seguidores y seguidos (tras seguir o dejar de seguir a alguien).
  Future<void> cargarSeguimiento() async {
    final api = seguidoresApi;
    if (api == null || usuario.isEmpty) return;
    try {
      final d = await api.de(usuario);
      if (d != null && d != seguimiento) {
        seguimiento = d;
        _avisar();
      }
    } catch (_) {
      // sin red se queda el número de antes
    }
  }

  /// Solo actualiza lo que se ve al instante (la acción real ya se hizo).
  void quitarDe(String id) {
    amigos = amigos?.where((x) => x.id != id).toList();
    solicitudes = solicitudes.where((x) => x.id != id).toList();
    enviadas = enviadas.where((x) => x.id != id).toList();
    _avisar();
  }

  void _avisar() {
    if (!_cerrado) notifyListeners();
  }

  @override
  void dispose() {
    _cerrado = true;
    super.dispose();
  }
}

/// Amigos como pantalla propia (desde Comunidad o un aviso). Dentro de Mensajes la misma vista va en
/// la pestaña «Amigos».
class AmigosPagina extends StatefulWidget {
  const AmigosPagina({super.key, this.seccion = SeccionAmigos.amigos});

  final SeccionAmigos seccion;

  @override
  State<AmigosPagina> createState() => _AmigosPaginaState();
}

class _AmigosPaginaState extends State<AmigosPagina> {
  ControladorAmigos? _c;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _c = ControladorAmigos(socialDe(context), usuario: Caudal.leer(context).cuenta.usuario)..cargar());
    });
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    final yo = Caudal.leer(context).cuenta.usuario;
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          const Text('Amigos', style: estiloTituloBarra),
          if (yo.isNotEmpty) Text('@$yo', style: estiloSecundario),
        ]),
      ),
      body: c == null
          ? const Center(child: CircularProgressIndicator())
          : AmigosCentro(controlador: c, inicial: widget.seccion),
    );
  }
}

/// «Amigos» con el número de solicitudes nuevas al lado (la pestaña de Mensajes).
class EtiquetaAmigos extends StatelessWidget {
  const EtiquetaAmigos(this.controlador, {super.key});
  final ControladorAmigos controlador;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: controlador,
        builder: (_, _) => Row(mainAxisSize: MainAxisSize.min, children: [
          const Flexible(child: Text('Amigos', maxLines: 1, overflow: TextOverflow.ellipsis)),
          if (controlador.nuevas > 0) ...[
            const SizedBox(width: 6),
            _Globito(controlador.nuevas, etiqueta: '${controlador.nuevas} solicitudes nuevas'),
          ],
        ]),
      );
}

class _Globito extends StatelessWidget {
  const _Globito(this.n, {required this.etiqueta});
  final int n;
  final String etiqueta;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
        decoration: BoxDecoration(color: C.acento, borderRadius: BorderRadius.circular(10)),
        child: Text(n > 99 ? '+99' : '$n',
            semanticsLabel: etiqueta,
            style: TextStyle(color: C.acentoTexto, fontSize: 11, fontWeight: FontWeight.w900)),
      );
}

String _desde(DateTime? t) {
  if (t == null) return '';
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'hace un momento';
  if (d.inHours < 1) return 'hace ${d.inMinutes} min';
  if (d.inDays < 1) return 'hace ${d.inHours} h';
  if (d.inDays < 30) return 'hace ${d.inDays} ${d.inDays == 1 ? 'día' : 'días'}';
  return '${t.day}/${t.month}/${t.year}';
}

// ============================================================ la vista completa

/// Buscador arriba, las cuatro partes en pastillas con su número y la lista de la parte elegida.
/// En Amigos y Solicitudes el buscador encuentra a cualquiera por su @usuario (y filtra a tus amigos);
/// en Seguidores y Seguidos busca dentro de esa lista.
class AmigosCentro extends StatefulWidget {
  const AmigosCentro({super.key, required this.controlador, this.inicial = SeccionAmigos.amigos});
  final ControladorAmigos controlador;
  final SeccionAmigos inicial;

  @override
  State<AmigosCentro> createState() => _AmigosCentroState();
}

class _AmigosCentroState extends State<AmigosCentro> {
  late SeccionAmigos _seccion = widget.inicial;
  final _campo = TextEditingController();
  final _foco = FocusNode();
  final Set<String> _ocupados = {};
  Timer? _espera;
  Contacto? _hallado;
  String _estado = '';
  bool _buscando = false;

  ControladorAmigos get _ctl => widget.controlador;

  @override
  void initState() {
    super.initState();
    // qué suenan mis amigos: la misma lista que el chat (como mucho una vez cada 45 s, sin temporizador)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) EscuchandoAmigos.i.refrescar(_ctl.social?.sesion);
    });
  }

  @override
  void dispose() {
    _espera?.cancel();
    _campo.dispose();
    _foco.dispose();
    super.dispose();
  }

  Future<void> _recargar() {
    EscuchandoAmigos.i.refrescar(_ctl.social?.sesion);
    return _ctl.cargar();
  }

  /// Lo escrito, sin la @ y en minúsculas.
  String get _escrito => _campo.text.trim().replaceFirst(RegExp(r'^@+'), '').toLowerCase();

  bool get _buscaGente => _seccion == SeccionAmigos.amigos || _seccion == SeccionAmigos.solicitudes;

  void _elegir(SeccionAmigos s) {
    if (s == _seccion) return;
    Haptico.seleccion();
    _espera?.cancel();
    _campo.clear();
    setState(() {
      _seccion = s;
      _hallado = null;
      _buscando = false;
      _estado = '';
    });
  }

  void _alEscribir(String _) {
    _espera?.cancel();
    if (!_buscaGente) {
      // Seguidores y Seguidos buscan solos (la lista espera un momento antes de preguntar)
      setState(() {});
      return;
    }
    final u = _escrito;
    setState(() {
      _hallado = null;
      _buscando = u.length >= 3;
      _estado = u.isEmpty ? '' : u.length < 3 ? 'Sigue escribiendo el usuario…' : 'Buscando…';
    });
    if (u.length < 3) return;
    _espera = Timer(const Duration(milliseconds: 450), () async {
      try {
        final r = await _ctl.social?.buscarPersona(u);
        if (!mounted || _escrito != u) return;
        setState(() {
          _buscando = false;
          _hallado = r;
          _estado = r == null ? 'No hay nadie con el usuario «$u». Revisa que esté bien escrito.' : '';
        });
      } catch (e) {
        if (mounted) {
          setState(() {
            _buscando = false;
            _estado = Social.error(e);
          });
        }
      }
    });
  }

  void _limpiar() {
    _campo.clear();
    _alEscribir('');
  }

  // ------------------------------------------------------------ acciones

  Future<void> _responder(Contacto c, bool acepta) async {
    final social = _ctl.social;
    final id = c.solicitudId;
    final s = Caudal.leer(context);
    if (social == null || id == null || _ocupados.contains(c.id)) return;
    setState(() => _ocupados.add(c.id));
    try {
      await social.responderSolicitud(id, acepta);
      s.avisar(acepta ? '¡Ahora tú y ${c.visible} son amigos!' : 'Rechazaste la solicitud de ${c.visible}.');
      await _ctl.cargar();
    } catch (e) {
      s.avisar(Social.error(e));
    } finally {
      if (mounted) setState(() => _ocupados.remove(c.id));
    }
  }

  Future<void> _cancelar(Contacto c) async {
    final social = _ctl.social;
    final s = Caudal.leer(context);
    if (social == null || _ocupados.contains(c.id)) return;
    setState(() => _ocupados.add(c.id));
    try {
      await social.cancelarSolicitud(c.id);
      _ctl.quitarDe(c.id);
      if (_hallado?.id == c.id) _hallado = _hallado?.conRelacion(Relacion.ninguna);
      s.avisar('Cancelaste la solicitud a ${c.visible}.');
    } catch (e) {
      s.avisar(Social.error(e));
    } finally {
      if (mounted) setState(() => _ocupados.remove(c.id));
    }
  }

  /// El botón de la persona encontrada: agregar, cancelar la solicitud, aceptarla o escribirle.
  Future<void> _accion(Contacto c) async {
    final social = _ctl.social;
    final s = Caudal.leer(context);
    if (social == null || _ocupados.contains(c.id)) return;
    switch (c.relacion) {
      case Relacion.amigo:
        return _escribir(c);
      case Relacion.enviada:
        return _cancelar(c);
      case Relacion.yo:
      case Relacion.bloqueado:
        return;
      default:
        setState(() => _ocupados.add(c.id));
        try {
          final r = await social.enviarSolicitud(c.id);
          s.avisar(Social.resultadoSolicitud(r, c.visible));
          if (mounted) setState(() => _hallado = _hallado?.conRelacion(Social.relacionTras(r)));
          unawaited(_ctl.cargar());
        } catch (e) {
          s.avisar(Social.error(e));
        } finally {
          if (mounted) setState(() => _ocupados.remove(c.id));
        }
    }
  }

  Future<void> _escribir(Contacto c) async {
    final sesion = Caudal.leer(context).cuenta.sesion;
    if (sesion == null) return;
    try {
      final id = await Chat(sesion).abrir(c.id);
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => ConversacionPagina(
              chat: ResumenChat(id: id, otro: c.id, usuario: c.usuario, nombre: c.nombre,
                  ultimo: DateTime.now(), fotoUrl: c.fotoUrl))));
    } catch (e) {
      if (mounted) Caudal.leer(context).avisar(Social.error(e));
    }
  }

  Future<void> _quitar(Contacto c) async {
    final social = _ctl.social;
    final s = Caudal.leer(context);
    final si = await confirmar(context, '¿Quitar a ${c.visible} de tus amigos?',
        'Dejarán de ser amigos y no podrán escribirse hasta enviar otra solicitud.', si: 'Quitar');
    if (!si || social == null) return;
    try {
      await social.quitarAmigo(c.id);
      _ctl.quitarDe(c.id);
      s.avisar('Ya no son amigos.');
    } catch (e) {
      s.avisar(Social.error(e));
    }
  }

  Future<void> _bloquear(Contacto c) async {
    final social = _ctl.social;
    final s = Caudal.leer(context);
    final si = await confirmar(context, '¿Bloquear a ${c.visible}?',
        'No podrán verse los perfiles, escribirse ni ver la música del otro. Podrás desbloquearlo desde Amigos.',
        si: 'Bloquear');
    if (!si || social == null) return;
    try {
      await social.bloquear(c.id);
      s.avisar('Bloqueaste a ${c.visible}.');
      unawaited(_ctl.cargar());
    } catch (e) {
      s.avisar(Social.error(e));
    }
  }

  Future<void> _desbloquear(Contacto c) async {
    final social = _ctl.social;
    final s = Caudal.leer(context);
    if (social == null) return;
    try {
      await social.desbloquear(c.id);
      s.avisar('Desbloqueaste a ${c.visible}.');
      unawaited(_ctl.cargar());
    } catch (e) {
      s.avisar(Social.error(e));
    }
  }

  void _verDirectorio() =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const DirectorioPagina()));

  // ------------------------------------------------------------ dibujo

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _ctl,
        builder: (context, _) => Column(children: [
          _buscador(),
          _pastillas(),
          Expanded(
            child: AnimatedSwitcher(
              duration: Mov.rapido,
              child: KeyedSubtree(key: ValueKey(_seccion), child: _cuerpo()),
            ),
          ),
        ]),
      );

  Widget _buscador() {
    final hint = switch (_seccion) {
      SeccionAmigos.seguidores => 'Buscar entre tus seguidores',
      SeccionAmigos.seguidos => 'Buscar entre quienes sigues',
      _ => 'Buscar por @usuario',
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.m, Esp.lado, Esp.s),
      child: TextField(
        controller: _campo,
        focusNode: _foco,
        autocorrect: false,
        enableSuggestions: false,
        textInputAction: TextInputAction.search,
        onChanged: _alEscribir,
        decoration: InputDecoration(
          hintText: hint,
          isDense: true,
          prefixIcon: const Icon(Icons.search_rounded),
          filled: true,
          fillColor: C.superficie2,
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
          suffixIcon: _buscando
              ? const Padding(padding: EdgeInsets.all(14),
                  child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)))
              : _campo.text.isEmpty
                  ? null
                  : IconButton(tooltip: 'Borrar búsqueda', icon: const Icon(Icons.close_rounded), onPressed: _limpiar),
        ),
      ),
    );
  }

  Widget _pastillas() {
    final ctl = _ctl;
    final seg = ctl.seguimiento;
    String? n(int? v) => v == null ? null : numeroCorto(v);
    final datos = <(SeccionAmigos, String, String?, bool)>[
      (SeccionAmigos.amigos, 'Amigos', n(ctl.amigos?.length), false),
      (SeccionAmigos.solicitudes, 'Solicitudes', ctl.nuevas > 0 ? '${ctl.nuevas}' : null, ctl.nuevas > 0),
      (SeccionAmigos.seguidores, 'Seguidores', n(seg?.seguidores), false),
      (SeccionAmigos.seguidos, 'Seguidos', n(seg?.seguidos), false),
    ];
    return SizedBox(
      height: 46,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: Esp.lado - 2),
        children: [
          for (final (s, texto, numero, destacado) in datos)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 4),
              child: _Pastilla(
                texto: texto,
                numero: numero,
                destacado: destacado,
                activa: s == _seccion,
                alPulsar: () => _elegir(s),
              ),
            ),
        ],
      ),
    );
  }

  Widget _cuerpo() {
    final ctl = _ctl;
    if (_buscaGente && _campo.text.trim().isNotEmpty) return _resultados();
    switch (_seccion) {
      case SeccionAmigos.seguidores:
      case SeccionAmigos.seguidos:
        final api = ctl.seguidoresApi;
        if (api == null || ctl.usuario.isEmpty) return errorAmable(const SinConexion(), ctl.cargar);
        return ListaSeguidores(
          usuario: ctl.usuario,
          nombre: ctl.usuario,
          propio: true,
          seguidos: _seccion == SeccionAmigos.seguidos,
          api: api,
          busqueda: _campo.text.trim(),
          alCambiarSeguimiento: ctl.cargarSeguimiento,
        );
      case SeccionAmigos.amigos:
      case SeccionAmigos.solicitudes:
        if (ctl.error != null && ctl.amigos == null) return errorAmable(ctl.error!, ctl.cargar);
        if (ctl.amigos == null) return const Center(child: CircularProgressIndicator());
        return _seccion == SeccionAmigos.amigos ? _amigos() : _solicitudes();
    }
  }

  Widget _titulo(String t, {String? detalle}) => Padding(
        padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.l, Esp.lado, 6),
        child: Row(children: [
          Text(t, style: estiloTituloSeccion.copyWith(fontSize: 17)),
          if (detalle != null) ...[const SizedBox(width: 8), Text(detalle, style: estiloSecundario)],
        ]),
      );

  Widget _textoSuave(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(Esp.lado, 2, Esp.lado, Esp.s),
        child: Text(t, style: estiloSecundario),
      );

  // ------------------------------------------------------------ búsqueda

  Widget _resultados() {
    final h = _hallado;
    final q = _escrito;
    final amigos = amigosQueCoinciden(_ctl.amigos ?? const [], q);
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.only(bottom: Esp.xxl),
      children: [
        if (h != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.s, Esp.lado, 0),
            child: Container(
              padding: const EdgeInsets.all(Esp.m),
              decoration: BoxDecoration(color: C.superficie, borderRadius: BorderRadius.circular(16), border: Border.all(color: C.borde)),
              child: Row(children: [
                InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: () => abrirPerfil(context, h.usuario),
                  child: AvatarPerfil(nombre: h.visible, fotoUrl: h.fotoUrl, marco: h.marco, userId: h.id, radio: 24),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: InkWell(
                    onTap: () => abrirPerfil(context, h.usuario),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      NombreEfecto(h.visible, efecto: h.efectoNombre, estilo: const TextStyle(fontWeight: FontWeight.w800)),
                      Text('@${h.usuario}', style: estiloSecundario),
                    ]),
                  ),
                ),
                if (h.relacion == Relacion.yo)
                  const Text('Eres tú', style: estiloSecundario)
                else
                  BotonAmistad(relacion: h.relacion, ocupado: _ocupados.contains(h.id), compacto: true, alPulsar: () => _accion(h)),
              ]),
            ),
          )
        else if (_estado.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(Esp.lado + 4, Esp.s, Esp.lado, 0),
            child: Text(_estado, style: estiloSecundario),
          ),
        if (amigos.isNotEmpty) ...[
          _titulo('Entre tus amigos', detalle: '${amigos.length}'),
          for (final c in amigos) _filaAmigo(c),
        ],
      ],
    );
  }

  // ------------------------------------------------------------ amigos

  Widget _amigos() {
    final ctl = _ctl;
    final amigos = ctl.amigos ?? const <Contacto>[];
    return RefreshIndicator(
      onRefresh: _recargar,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: Esp.xxl),
        children: [
          // «Tus amigos esta semana» (supabase/estadisticas_perfil.sql); sin frases no ocupa lugar
          if (ctl.social != null && amigos.isNotEmpty)
            FilaAmigosEstaSemana(key: const ValueKey('amigos_esta_semana'), api: EstadisticasApi.de(ctl.social!.sesion)),
          if (amigos.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: Esp.l),
              child: Vacio(
                icono: Icons.group_add_rounded,
                titulo: 'Todavía no tienes amigos en Caudal',
                texto: 'Busca a alguien por su usuario arriba o descubre gente en «Perfiles de Caudal». '
                    'Cuando acepten tu solicitud, podrán escribirse.',
                textoAccion: 'Perfiles de Caudal',
                iconoAccion: Icons.explore_rounded,
                alAccion: _verDirectorio,
              ),
            )
          else ...[
            _titulo('Tus amigos', detalle: '${amigos.length}'),
            for (final (i, c) in amigos.indexed) Entrada(indice: i, child: _filaAmigo(c)),
          ],
          if (ctl.bloqueados.isNotEmpty)
            Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: const EdgeInsets.symmetric(horizontal: Esp.lado),
                title: Text('Personas bloqueadas (${ctl.bloqueados.length})', style: estiloTituloSeccion.copyWith(fontSize: 15)),
                children: [
                  for (final c in ctl.bloqueados)
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: Esp.lado),
                      leading: AvatarPerfil(nombre: c.visible, fotoUrl: c.fotoUrl, marco: c.marco, userId: c.id, radio: 20),
                      title: Text(c.visible),
                      subtitle: Text('@${c.usuario}', style: estiloSecundario),
                      trailing: OutlinedButton(onPressed: () => _desbloquear(c), child: const Text('Desbloquear')),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _filaAmigo(Contacto c) => ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: Esp.lado, vertical: 2),
        leading: AvatarPerfil(nombre: c.visible, fotoUrl: c.fotoUrl, marco: c.marco, userId: c.id, radio: 24),
        title: NombreEfecto(c.visible, efecto: c.efectoNombre, estilo: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: ValueListenableBuilder(
          valueListenable: EscuchandoAmigos.i,
          builder: (_, _, _) {
            final e = EscuchandoAmigos.i.de(c.id);
            return e == null
                ? Text('@${c.usuario}', maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario)
                : LineaEscuchando(e: e);
          },
        ),
        onTap: () => abrirPerfil(context, c.usuario),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          ValueListenableBuilder(
            valueListenable: EscuchandoAmigos.i,
            builder: (context, _, _) {
              final e = EscuchandoAmigos.i.de(c.id);
              if (e == null) return const SizedBox.shrink();
              return IconButton(
                tooltip: e.sala != null ? 'Unirme a la sala de ${c.visible}' : 'Escuchar juntos con ${c.visible}',
                icon: Icon(Icons.headphones_rounded, color: C.acento),
                onPressed: () => escucharConAmigo(context, e),
              );
            },
          ),
          IconButton(
            tooltip: 'Escribir a ${c.visible}',
            icon: Icon(Icons.chat_bubble_outline_rounded, color: C.acento),
            onPressed: () => _escribir(c),
          ),
          PopupMenuButton<String>(
            tooltip: 'Más opciones',
            color: C.superficie2,
            onSelected: (v) {
              if (v == 'perfil') {
                abrirPerfil(context, c.usuario);
              } else if (v == 'quitar') {
                _quitar(c);
              } else {
                _bloquear(c);
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'perfil',
                  child: ListTile(dense: true, leading: Icon(Icons.account_circle_outlined), title: Text('Ver perfil'))),
              PopupMenuItem(value: 'quitar',
                  child: ListTile(dense: true, leading: Icon(Icons.person_remove_alt_1_rounded), title: Text('Quitar de amigos'))),
              PopupMenuItem(value: 'bloquear',
                  child: ListTile(dense: true, leading: Icon(Icons.block_rounded), title: Text('Bloquear'))),
            ],
          ),
        ]),
      );

  // ------------------------------------------------------------ solicitudes

  Widget _solicitudes() {
    final ctl = _ctl;
    if (ctl.solicitudes.isEmpty && ctl.enviadas.isEmpty) {
      return RefreshIndicator(
        onRefresh: ctl.cargar,
        child: ListView(physics: const AlwaysScrollableScrollPhysics(), children: const [
          SizedBox(height: 40),
          Vacio(
            icono: Icons.mark_email_unread_outlined,
            titulo: 'No hay solicitudes',
            texto: 'Cuando alguien quiera ser tu amigo, su solicitud llegará aquí. Las que tú envíes '
                'también se ven aquí mientras esperan respuesta. Nadie puede escribirte sin que lo aceptes.',
          ),
        ]),
      );
    }
    return RefreshIndicator(
      onRefresh: ctl.cargar,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: Esp.xxl),
        children: [
          _titulo('Recibidas', detalle: ctl.solicitudes.isEmpty ? null : '${ctl.solicitudes.length}'),
          if (ctl.solicitudes.isEmpty) _textoSuave('No tienes solicitudes nuevas.'),
          for (final (i, c) in ctl.solicitudes.indexed) Entrada(indice: i, child: _filaRecibida(c)),
          _titulo('Enviadas', detalle: ctl.enviadas.isEmpty ? null : '${ctl.enviadas.length}'),
          if (ctl.enviadas.isEmpty)
            _textoSuave('No tienes solicitudes esperando respuesta.')
          else
            _textoSuave('Esperan respuesta. Puedes cancelarlas cuando quieras.'),
          for (final c in ctl.enviadas) _filaEnviada(c),
        ],
      ),
    );
  }

  Widget _filaRecibida(Contacto c) {
    final ocupado = _ocupados.contains(c.id);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: Esp.lado, vertical: 4),
      leading: AvatarPerfil(nombre: c.visible, fotoUrl: c.fotoUrl, marco: c.marco, userId: c.id, radio: 24),
      title: NombreEfecto(c.visible, efecto: c.efectoNombre, estilo: const TextStyle(fontWeight: FontWeight.w800)),
      subtitle: Text('@${c.usuario} · ${_desde(c.fecha)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
      onTap: () => abrirPerfil(context, c.usuario),
      trailing: ocupado
          ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
          : Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(
                tooltip: 'Rechazar la solicitud de ${c.visible}',
                style: IconButton.styleFrom(backgroundColor: C.superficie3),
                icon: const Icon(Icons.close_rounded),
                onPressed: () => _responder(c, false),
              ),
              const SizedBox(width: 6),
              IconButton.filled(
                tooltip: 'Aceptar la solicitud de ${c.visible}',
                style: IconButton.styleFrom(backgroundColor: C.acento, foregroundColor: C.acentoTexto),
                icon: const Icon(Icons.check_rounded),
                onPressed: () => _responder(c, true),
              ),
            ]),
    );
  }

  Widget _filaEnviada(Contacto c) {
    final ocupado = _ocupados.contains(c.id);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: Esp.lado, vertical: 2),
      leading: AvatarPerfil(nombre: c.visible, fotoUrl: c.fotoUrl, marco: c.marco, userId: c.id, radio: 22),
      title: NombreEfecto(c.visible, efecto: c.efectoNombre, estilo: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(
          c.fecha == null ? '@${c.usuario} · esperando respuesta' : '@${c.usuario} · enviada ${_desde(c.fecha)}',
          maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
      onTap: () => abrirPerfil(context, c.usuario),
      trailing: ocupado
          ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
          : OutlinedButton(
              onPressed: () => _cancelar(c),
              style: OutlinedButton.styleFrom(
                foregroundColor: C.texto2,
                shape: const StadiumBorder(),
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                side: BorderSide(color: C.texto3.withValues(alpha: 0.45)),
              ),
              child: Text('Cancelar', semanticsLabel: 'Cancelar la solicitud a ${c.visible}'),
            ),
    );
  }
}

/// Tus amigos cuyo nombre o usuario contienen [q] (sin distinguir mayúsculas).
List<Contacto> amigosQueCoinciden(List<Contacto> amigos, String q) {
  final t = q.trim().replaceFirst(RegExp(r'^@+'), '').toLowerCase();
  if (t.isEmpty) return const [];
  return [for (final c in amigos) if (c.usuario.toLowerCase().contains(t) || c.visible.toLowerCase().contains(t)) c];
}

/// Una pastilla de las de arriba: «Seguidores 128». La elegida va rellena con el color de acento.
class _Pastilla extends StatelessWidget {
  const _Pastilla({required this.texto, required this.activa, required this.alPulsar, this.numero, this.destacado = false});
  final String texto;
  final String? numero;
  final bool activa;
  final bool destacado;
  final VoidCallback alPulsar;

  @override
  Widget build(BuildContext context) {
    final fondo = activa ? C.acento : C.superficie2;
    final color = activa ? C.acentoTexto : C.texto;
    return Semantics(
      button: true,
      selected: activa,
      label: numero == null ? texto : '$texto: $numero',
      excludeSemantics: true,
      child: Material(
        color: fondo,
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: alPulsar,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(texto, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: color)),
              if (numero != null) ...[
                const SizedBox(width: 6),
                if (destacado && !activa)
                  _Globito(int.tryParse(numero!) ?? 0, etiqueta: '$numero nuevas')
                else
                  Text(numero!,
                      style: TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w700,
                          color: activa ? C.acentoTexto.withValues(alpha: 0.8) : C.texto2)),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}
