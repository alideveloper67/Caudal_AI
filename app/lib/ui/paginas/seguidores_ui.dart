import 'dart:async';

import 'package:flutter/material.dart';

import '../../nucleo/nube.dart';
import '../../nucleo/seguidores.dart';
import '../comunes.dart';
import '../plataforma.dart';
import '../servicios.dart';
import '../tema.dart';
import 'perfil_comun.dart';

// Seguir sin ser amigos (supabase/seguidores.sql): el botón «Seguir / Siguiendo» del perfil ajeno,
// los contadores «seguidores · seguidos» y las dos listas con buscador. Seguir no abre el chat:
// eso sigue siendo cosa de amigos.

/// La capa de datos de los seguidores (null sin sesión).
SeguidoresApi? seguidoresDe(BuildContext context) {
  final s = socialDe(context)?.sesion;
  return s == null ? null : SeguidoresApi(s);
}

// ============================================================ botón del perfil

/// «Seguir» (contorno del color de acento) o «Siguiendo» (discreto). Se distingue de «Agregar»
/// (relleno, con la silueta de persona), que es la amistad.
class BotonSeguir extends StatelessWidget {
  const BotonSeguir({super.key, required this.sigo, required this.alPulsar, this.ocupado = false,
      this.compacto = false, this.texto});

  final bool sigo;
  final VoidCallback? alPulsar;
  final bool ocupado;
  final bool compacto;

  /// Texto propio (p. ej. «Seguir de vuelta»); por defecto «Seguir» / «Siguiendo».
  final String? texto;

  @override
  Widget build(BuildContext context) {
    final etiqueta = texto ?? (sigo ? 'Siguiendo' : 'Seguir');
    final color = sigo ? C.texto2 : C.acento;
    final relleno = EdgeInsets.symmetric(horizontal: compacto ? 12 : 18, vertical: compacto ? 8 : 12);
    return Semantics(
      button: true,
      toggled: sigo,
      hint: sigo ? 'Toca para dejar de seguir' : 'Verás lo que comparte. No los hace amigos.',
      child: OutlinedButton(
        onPressed: alPulsar == null || ocupado
            ? null
            : () {
                Haptico.seleccion();
                alPulsar!();
              },
        style: OutlinedButton.styleFrom(
          foregroundColor: color,
          disabledForegroundColor: color.withValues(alpha: 0.6),
          backgroundColor: sigo ? C.superficie2.withValues(alpha: 0.6) : C.acento.withValues(alpha: 0.08),
          shape: const StadiumBorder(),
          padding: relleno,
          minimumSize: Size(0, compacto ? 36 : 44),
          side: BorderSide(color: sigo ? C.texto3.withValues(alpha: 0.45) : C.acento.withValues(alpha: 0.85), width: 1.4),
          textStyle: TextStyle(fontSize: compacto ? 13 : 14.5, fontWeight: FontWeight.w800),
        ),
        child: AnimatedSwitcher(
          duration: Mov.rapido,
          child: Row(key: ValueKey(etiqueta), mainAxisSize: MainAxisSize.min, children: [
            Icon(sigo ? Icons.check_rounded : Icons.add_rounded, size: compacto ? 16 : 18),
            const SizedBox(width: 6),
            Text(etiqueta),
          ]),
        ),
      ),
    );
  }
}

/// El botón del perfil ajeno, atado a su [SeguimientoControl]. No sale si no se puede seguir.
class BotonSeguirPerfil extends StatelessWidget {
  const BotonSeguirPerfil({super.key, required this.control});
  final SeguimientoControl control;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: control,
        builder: (context, _) {
          final d = control.dato;
          if (d == null || !d.mostrarBoton) return const SizedBox.shrink();
          return BotonSeguir(
            sigo: d.loSigo,
            ocupado: control.ocupado,
            texto: !d.loSigo && d.meSigue ? 'Seguir de vuelta' : null,
            alPulsar: () async {
              final aviso = await control.alternar();
              if (aviso != null && context.mounted) Caudal.leer(context).avisar(aviso);
            },
          );
        },
      );
}

// ============================================================ contadores

/// «128 seguidores · 12 seguidos»: cada número abre su lista. En el perfil ajeno, si te sigue,
/// lo dice al lado.
class ContadoresSeguimiento extends StatelessWidget {
  const ContadoresSeguimiento({super.key, required this.control, required this.nombre, this.propio = false});

  final SeguimientoControl control;
  final String nombre;
  final bool propio;

  void _abrir(BuildContext context, int pestana) {
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => SeguidoresPagina(
            usuario: control.usuario, nombre: nombre, propio: propio, inicial: pestana, api: control.api)))
        // al volver, los números pueden haber cambiado (seguir de vuelta desde la lista)
        .then((_) => control.cargar());
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: control,
        builder: (context, _) {
          final d = control.dato;
          if (d == null) return const SizedBox.shrink();
          return Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 2,
            runSpacing: 4,
            children: [
              _Contador(
                  numero: d.seguidores,
                  etiqueta: d.seguidores == 1 ? 'seguidor' : 'seguidores',
                  alPulsar: () => _abrir(context, 0)),
              const Text('·', style: TextStyle(color: C.texto3, fontWeight: FontWeight.w900)),
              _Contador(
                  numero: d.seguidos,
                  etiqueta: d.seguidos == 1 ? 'seguido' : 'seguidos',
                  alPulsar: () => _abrir(context, 1)),
              if (!propio && d.meSigue) ...[
                const SizedBox(width: 6),
                const _TeSigue(),
              ],
            ],
          );
        },
      );
}

class _Contador extends StatelessWidget {
  const _Contador({required this.numero, required this.etiqueta, required this.alPulsar});
  final int numero;
  final String etiqueta;
  final VoidCallback alPulsar;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: '$numero $etiqueta. Ver la lista',
        excludeSemantics: true,
        child: InkWell(
          onTap: alPulsar,
          borderRadius: BorderRadius.circular(999),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic, children: [
                AnimatedSwitcher(
                  duration: Mov.normal,
                  transitionBuilder: (hijo, a) => FadeTransition(
                      opacity: a,
                      child: SlideTransition(
                          position: Tween(begin: const Offset(0, 0.35), end: Offset.zero)
                              .animate(CurvedAnimation(parent: a, curve: Mov.curva)),
                          child: hijo)),
                  child: Text(numeroCorto(numero),
                      key: ValueKey(numero),
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: C.texto)),
                ),
                const SizedBox(width: 5),
                Text(etiqueta, style: const TextStyle(fontSize: 13.5, color: C.texto2, fontWeight: FontWeight.w600)),
              ]),
            ),
          ),
        ),
      );
}

class _TeSigue extends StatelessWidget {
  const _TeSigue();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: C.superficie3,
          borderRadius: BorderRadius.circular(6),
        ),
        child: const Text('Te sigue', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: C.texto2)),
      );
}

// ============================================================ listas

/// Las dos listas (seguidores y seguidos) de una persona, con buscador y paginación al llegar al final.
class SeguidoresPagina extends StatelessWidget {
  const SeguidoresPagina(
      {super.key, required this.usuario, required this.nombre, this.propio = false, this.inicial = 0, this.api});

  final String usuario;
  final String nombre;
  final bool propio;

  /// 0 = seguidores, 1 = seguidos.
  final int inicial;

  /// La capa de datos (sin ella se toma la de la sesión abierta).
  final SeguidoresApi? api;

  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 2,
        initialIndex: inicial.clamp(0, 1),
        child: Scaffold(
          appBar: AppBar(
            title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(propio ? 'Tu comunidad' : nombre, style: estiloTituloBarra.copyWith(fontSize: 20),
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              Text('@$usuario', style: estiloSecundario),
            ]),
            bottom: TabBar(
              indicatorColor: C.acento,
              labelColor: C.texto,
              unselectedLabelColor: C.texto2,
              labelStyle: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800),
              tabs: const [Tab(text: 'Seguidores'), Tab(text: 'Seguidos')],
            ),
          ),
          body: TabBarView(children: [
            ListaSeguidores(usuario: usuario, nombre: nombre, propio: propio, seguidos: false, api: api),
            ListaSeguidores(usuario: usuario, nombre: nombre, propio: propio, seguidos: true, api: api),
          ]),
        ),
      );
}

/// Una de las dos listas (seguidores o seguidos) con su buscador y paginación. También la usa la
/// pantalla de Amigos: allí el buscador es el de arriba de la pantalla ([busqueda]) y no se dibuja otro.
class ListaSeguidores extends StatefulWidget {
  const ListaSeguidores(
      {super.key, required this.usuario, required this.nombre, required this.propio, required this.seguidos, this.api,
      this.busqueda, this.alCambiarSeguimiento});
  final SeguidoresApi? api;
  final String usuario;
  final String nombre;
  final bool propio;
  final bool seguidos;

  /// El texto de un buscador de fuera. Con él, la lista no lleva buscador propio.
  final String? busqueda;

  /// Tras seguir o dejar de seguir desde la lista (para refrescar contadores).
  final VoidCallback? alCambiarSeguimiento;

  @override
  State<ListaSeguidores> createState() => _ListaSeguidoresState();
}

class _ListaSeguidoresState extends State<ListaSeguidores> with AutomaticKeepAliveClientMixin {
  final _campo = TextEditingController();
  final _scroll = ScrollController();
  final _ocupados = <String>{};
  Timer? _espera;
  SeguidoresApi? _api;
  List<Seguidor> _lista = [];
  bool _cargando = true;
  bool _masCargando = false;
  bool _hayMas = true;
  Object? _error;
  int _pedido = 0;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_alDesplazar);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _api = widget.api ?? seguidoresDe(context);
      _cargar();
    });
  }

  @override
  void didUpdateWidget(ListaSeguidores old) {
    super.didUpdateWidget(old);
    if (widget.busqueda != old.busqueda) {
      _espera?.cancel();
      _espera = Timer(const Duration(milliseconds: 350), _cargar);
    }
  }

  @override
  void dispose() {
    _espera?.cancel();
    _campo.dispose();
    _scroll.dispose();
    super.dispose();
  }

  String get _busqueda => widget.busqueda ?? _campo.text;

  Future<List<Seguidor>> _pedir(int desde) {
    final api = _api!;
    return widget.seguidos
        ? api.seguidos(widget.usuario, busqueda: _busqueda, desde: desde)
        : api.seguidores(widget.usuario, busqueda: _busqueda, desde: desde);
  }

  Future<void> _cargar() async {
    if (!mounted) return;
    if (_api == null) {
      setState(() {
        _cargando = false;
        _error = const SinConexionSeguidores();
      });
      return;
    }
    final n = ++_pedido;
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      final r = await _pedir(0);
      if (!mounted || n != _pedido) return;
      setState(() {
        _lista = r;
        _hayMas = r.length >= SeguidoresApi.porPagina;
        _cargando = false;
      });
    } catch (e) {
      if (!mounted || n != _pedido) return;
      setState(() {
        _error = e;
        _cargando = false;
      });
    }
  }

  Future<void> _mas() async {
    if (_masCargando || !_hayMas || _cargando || _api == null) return;
    final n = _pedido;
    setState(() => _masCargando = true);
    try {
      final r = await _pedir(_lista.length);
      if (!mounted || n != _pedido) return;
      final ya = {for (final x in _lista) x.usuario};
      setState(() {
        _lista = [..._lista, ...r.where((x) => !ya.contains(x.usuario))];
        _hayMas = r.length >= SeguidoresApi.porPagina;
      });
    } catch (_) {
      // se reintentará al volver a llegar al final
    } finally {
      if (mounted) setState(() => _masCargando = false);
    }
  }

  void _alDesplazar() {
    if (_scroll.position.extentAfter < 400) _mas();
  }

  void _alEscribir(String _) {
    _espera?.cancel();
    _espera = Timer(const Duration(milliseconds: 350), _cargar);
    setState(() {}); // la «x» del buscador
  }

  Future<void> _alternar(Seguidor x) async {
    final api = _api;
    if (api == null || _ocupados.contains(x.usuario)) return;
    final seguir = !x.loSigo;
    void poner(Seguidor nuevo) =>
        setState(() => _lista = [for (final y in _lista) y.usuario == x.usuario ? nuevo : y]);
    _ocupados.add(x.usuario);
    poner(x.conLoSigo(seguir));
    try {
      final r = seguir ? await api.seguir(x.usuario) : await api.dejarDeSeguir(x.usuario);
      if (!mounted) return;
      poner(x.conLoSigo(r.sigue));
      if (r.sigue == seguir) widget.alCambiarSeguimiento?.call();
      final aviso = seguir ? r.aviso : null;
      if (aviso != null) Caudal.leer(context).avisar(aviso);
    } catch (e) {
      if (!mounted) return;
      poner(x);
      Caudal.leer(context).avisar(e is ErrorNube ? e.mensaje : 'No se pudo conectar. Revisa tu internet y vuelve a probar.');
    } finally {
      _ocupados.remove(x.usuario);
      if (mounted) setState(() {});
    }
  }

  Widget _vacio() {
    final busca = _busqueda.trim();
    if (busca.isNotEmpty) {
      return Vacio(
          icono: Icons.search_off_rounded,
          titulo: 'Nadie coincide con «$busca»',
          texto: 'Prueba con otra parte del nombre o del usuario.');
    }
    final (titulo, texto) = switch ((widget.seguidos, widget.propio)) {
      (false, true) => ('Todavía nadie te sigue',
          'Cuando alguien empiece a seguirte aparecerá aquí. Comparte tu perfil para que te encuentren.'),
      (true, true) => ('Todavía no sigues a nadie',
          'Sigue a DJs y artistas desde su perfil para ver lo que comparten, sin necesidad de ser amigos.'),
      (false, false) => ('Aún no tiene seguidores', 'Sé la primera persona en seguir a ${widget.nombre}.'),
      (true, false) => ('Todavía no sigue a nadie', 'Cuando ${widget.nombre} siga a alguien, aparecerá aquí.'),
    };
    return Vacio(icono: widget.seguidos ? Icons.person_search_rounded : Icons.group_rounded, titulo: titulo, texto: texto);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final Widget buscador = widget.busqueda != null ? const SizedBox.shrink() : Padding(
      padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.m, Esp.lado, Esp.s),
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
                    _alEscribir('');
                  },
                ),
        ),
      ),
    );
    final Widget cuerpo;
    if (_cargando && _lista.isEmpty) {
      cuerpo = const Center(child: CircularProgressIndicator());
    } else if (_error != null && _lista.isEmpty) {
      cuerpo = SingleChildScrollView(child: errorAmable(_error!, _cargar));
    } else if (_lista.isEmpty) {
      cuerpo = SingleChildScrollView(child: _vacio());
    } else {
      cuerpo = RefreshIndicator(
        onRefresh: _cargar,
        child: ListView.builder(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: Esp.xxl),
          itemCount: _lista.length + (_masCargando ? 1 : 0),
          itemBuilder: (context, i) {
            if (i >= _lista.length) {
              return const Padding(
                  padding: EdgeInsets.all(Esp.l), child: Center(child: CircularProgressIndicator(strokeWidth: 2)));
            }
            final x = _lista[i];
            return FilaSeguidor(
              key: ValueKey(x.usuario),
              seguidor: x,
              ocupado: _ocupados.contains(x.usuario),
              alAbrir: () => abrirPerfil(context, x.usuario),
              alSeguir: x.esYo ? null : () => _alternar(x),
            );
          },
        ),
      );
    }
    return Column(children: [buscador, Expanded(child: cuerpo)]);
  }
}

/// Una persona en la lista: foto, nombre, @usuario («te sigue» si es el caso) y su botón.
class FilaSeguidor extends StatelessWidget {
  const FilaSeguidor({super.key, required this.seguidor, required this.alAbrir, this.alSeguir, this.ocupado = false});

  final Seguidor seguidor;
  final VoidCallback alAbrir;

  /// Null en la fila propia (no hay botón).
  final VoidCallback? alSeguir;
  final bool ocupado;

  @override
  Widget build(BuildContext context) {
    final x = seguidor;
    final detalle = x.esYo ? 'Tú' : (x.meSigue ? '@${x.usuario} · te sigue' : '@${x.usuario}');
    return InkWell(
      onTap: alAbrir,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Esp.lado, vertical: 10),
        child: Row(children: [
          AvatarPerfil(nombre: x.visible, fotoUrl: x.fotoUrl, radio: 24, userId: x.id),
          const SizedBox(width: Esp.m),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(x.visible, style: estiloTituloFila, maxLines: 1, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 2),
              Text(detalle, style: estiloSecundario, maxLines: 1, overflow: TextOverflow.ellipsis),
            ]),
          ),
          if (alSeguir != null) ...[
            const SizedBox(width: Esp.s),
            BotonSeguir(sigo: x.loSigo, texto: x.textoBoton, compacto: true, ocupado: ocupado, alPulsar: alSeguir),
          ],
        ]),
      ),
    );
  }
}

/// Sin sesión las listas no se pueden pedir.
class SinConexionSeguidores extends ErrorNube {
  const SinConexionSeguidores() : super('Esta función necesita internet. Vuelve a abrir Caudal con conexión.');
}
