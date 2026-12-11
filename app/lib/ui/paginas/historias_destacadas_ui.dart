// Historias destacadas (ver lib/nucleo/historias_destacadas.dart y supabase/historias_destacadas.sql),
// beneficio de donador:
//  - [FilaDestacadas]: los círculos bajo el encabezado del perfil (un toque abre el visor de historias de
//    siempre; en el mío, mantener pulsado o «Editar» las gestiona y el «+» crea una nueva);
//  - [destacarHistoria]: la hoja «Destacar» del visor de mis historias (guardar en una o crear otra);
//  - [invitarDestacadas]: lo que ve quien todavía no dona.
//
// Si dejo de donar, mis destacadas quedan ocultas para los demás (no se borran): aquí se ven apagadas con
// el aviso y la invitación. Nada pesado: portadas en caché y una fila que no se anima.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../nucleo/historias.dart';
import '../../nucleo/historias_destacadas.dart';
import '../../nucleo/nube.dart' show Sesion;
import '../../nucleo/premium.dart' show Premium;
import '../../nucleo/social.dart' show Social;
import '../comunes.dart';
import '../premium/candado_donador.dart' show CandadoDonador;
import '../servicios.dart';
import '../tema.dart';
import 'donar.dart' show AvisoDonar;
import 'historias_ui.dart' show AccionesDestacada, abrirHistorias, historiasApiDe;

const _oro = Color(0xFFFFCF5A);
const _oroClaro = Color(0xFFFFE08A);

DestacadasApi? destacadasApiDe(BuildContext context) {
  try {
    final Sesion? s = Caudal.leer(context).cuenta.sesion;
    return s == null || s.acceso.isEmpty ? null : DestacadasApi.de(s);
  } catch (_) {
    return null;
  }
}

String _miUsuario(BuildContext context) {
  try {
    return Caudal.leer(context).cuenta.usuario;
  } catch (_) {
    return '';
  }
}

Future<T?> _hoja<T>(BuildContext context, Widget hijo) => showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      useRootNavigator: true,
      backgroundColor: C.panel,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
      builder: (_) => hijo,
    );

Widget _asa() => Center(
      child: Container(
        margin: const EdgeInsets.only(top: 10, bottom: 8),
        width: 38,
        height: 4,
        decoration: BoxDecoration(color: C.texto3, borderRadius: BorderRadius.circular(2)),
      ),
    );

/// Lo que ve quien todavía no dona al tocar «Destacar».
Future<void> invitarDestacadas(BuildContext context) => _hoja<void>(
      context,
      const SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(Esp.lado, 0, Esp.lado, Esp.xl),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(height: 10),
            CandadoDonador(
              icono: Icons.bookmark_rounded,
              titulo: 'Historias destacadas',
              texto: 'Guarda tus historias favoritas en colecciones con nombre y portada. Salen como círculos en tu '
                  'perfil y no se borran a las 24 horas.',
            ),
          ]),
        ),
      ),
    );

/// «Destacar» una historia mía: elegir en qué destacada guardarla (o crear una). Sin beneficios, la
/// invitación. Devuelve un aviso corto para enseñar en el visor (o null si no cambió nada).
Future<String?> destacarHistoria(BuildContext context, Historia h, {DestacadasApi? api, String? usuario}) async {
  if (!Premium.i.activo) {
    await invitarDestacadas(context);
    return null;
  }
  final a = api ?? destacadasApiDe(context);
  if (a == null) return 'Inicia sesión para destacar tus historias.';
  final u = usuario ?? _miUsuario(context);
  return _hoja<String>(context, _HojaDestacar(api: a, usuario: u, historia: h));
}

class _HojaDestacar extends StatefulWidget {
  const _HojaDestacar({required this.api, required this.usuario, required this.historia});
  final DestacadasApi api;
  final String usuario;
  final Historia historia;

  @override
  State<_HojaDestacar> createState() => _HojaDestacarState();
}

class _HojaDestacarState extends State<_HojaDestacar> {
  DestacadasPerfil? _mias;
  bool _cargando = true;
  bool _ocupado = false;
  String? _error;
  String? _hecho;
  final _nombre = TextEditingController();

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  @override
  void dispose() {
    _nombre.dispose();
    super.dispose();
  }

  Future<void> _cargar() async {
    try {
      final m = await widget.api.de(widget.usuario);
      if (mounted) setState(() => _mias = m);
    } catch (e) {
      if (mounted) setState(() => _error = Social.error(e));
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  Future<void> _hacer(Future<DestacadasPerfil?> Function() accion, String aviso) async {
    if (_ocupado) return;
    setState(() {
      _ocupado = true;
      _error = null;
    });
    try {
      final r = await accion();
      if (!mounted) return;
      setState(() {
        if (r != null) _mias = r;
        _hecho = aviso;
      });
    } catch (e) {
      if (mounted) setState(() => _error = Social.error(e));
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  void _alternar(Destacada d) {
    final h = widget.historia;
    final dentro = d.historias.where((x) => x.original == h.id).firstOrNull;
    if (dentro != null) {
      _hacer(() => widget.api.quitar(d.id, dentro.id), 'Quitada de «${d.nombre}».');
    } else {
      _hacer(() => widget.api.anadir(d.id, h.id), 'Guardada en «${d.nombre}».');
    }
  }

  void _crear() {
    final n = Destacada.limpiarNombre(_nombre.text);
    if (n.isEmpty) {
      setState(() => _error = 'Ponle un nombre a tu destacada.');
      return;
    }
    _nombre.clear();
    FocusScope.of(context).unfocus();
    _hacer(() => widget.api.crear(n, historia: widget.historia.id), 'Guardada en «$n».');
  }

  @override
  Widget build(BuildContext context) {
    final m = _mias;
    final cols = m?.colecciones ?? const <Destacada>[];
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(Esp.lado, 0, Esp.lado, Esp.l), children: [
            _asa(),
            Row(children: [
              const Icon(Icons.bookmark_rounded, color: _oro),
              const SizedBox(width: 8),
              const Expanded(child: Text('Destacar en tu perfil', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900))),
              TextButton(onPressed: () => Navigator.of(context).pop(_hecho), child: const Text('Listo')),
            ]),
            const Text('Las destacadas no se borran a las 24 horas. Las ven quienes pueden ver tus historias.',
                style: estiloSecundario),
            const SizedBox(height: 14),
            if (_cargando)
              const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
            else ...[
              for (final d in cols)
                _FilaColeccion(
                  destacada: d,
                  marcada: d.tiene(widget.historia.id),
                  llena: d.historias.length >= (m?.maximoHistorias ?? 50) && !d.tiene(widget.historia.id),
                  activo: !_ocupado,
                  alPulsar: () => _alternar(d),
                ),
              if (m == null || m.colecciones.length < m.maximo) ...[
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _nombre,
                      maxLength: Destacada.maxNombre,
                      enabled: !_ocupado,
                      textCapitalization: TextCapitalization.sentences,
                      onSubmitted: (_) => _crear(),
                      decoration: InputDecoration(
                        counterText: '',
                        hintText: cols.isEmpty ? 'Nombre de tu primera destacada' : 'Nueva destacada',
                        prefixIcon: const Icon(Icons.add_rounded),
                        filled: true,
                        fillColor: C.superficie2,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _ocupado ? null : _crear,
                    style: FilledButton.styleFrom(backgroundColor: _oro, foregroundColor: Colors.black, shape: const StadiumBorder()),
                    child: const Text('Crear', style: TextStyle(fontWeight: FontWeight.w900)),
                  ),
                ]),
              ] else
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('Ya tienes ${m.maximo} destacadas: borra una desde tu perfil para crear otra.', style: estiloDetalle),
                ),
            ],
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(_error!, style: const TextStyle(color: C.error, fontWeight: FontWeight.w700)),
              )
            else if (_hecho != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(_hecho!, style: const TextStyle(color: C.texto2, fontWeight: FontWeight.w700)),
              ),
          ]),
        ),
      ),
    );
  }
}

class _FilaColeccion extends StatelessWidget {
  const _FilaColeccion(
      {required this.destacada, required this.marcada, required this.llena, required this.activo, required this.alPulsar});
  final Destacada destacada;
  final bool marcada;
  final bool llena;
  final bool activo;
  final VoidCallback alPulsar;

  @override
  Widget build(BuildContext context) {
    final d = destacada;
    return Semantics(
      button: true,
      selected: marcada,
      label: '${d.nombre}, ${d.total == 1 ? '1 historia' : '${d.total} historias'}${marcada ? ', ya está guardada aquí' : ''}',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: activo && !llena ? alPulsar : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
          child: Row(children: [
            _Circulo(destacada: d, lado: 50, anillo: marcada ? _oro : C.borde),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(d.nombre, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800)),
                Text(llena ? 'Está llena' : (d.total == 1 ? '1 historia' : '${d.total} historias'), style: estiloDetalle),
              ]),
            ),
            AnimatedSwitcher(
              duration: Mov.rapido,
              child: Icon(marcada ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                  key: ValueKey(marcada), color: marcada ? _oro : C.texto3),
            ),
          ]),
        ),
      ),
    );
  }
}

/// El círculo de una destacada: su portada dentro de un aro.
class _Circulo extends StatelessWidget {
  const _Circulo({required this.destacada, required this.lado, required this.anillo, this.apagado = false});
  final Destacada destacada;
  final double lado;
  final Color anillo;
  final bool apagado;

  @override
  Widget build(BuildContext context) {
    final url = destacada.portada?.cancion.miniatura ?? '';
    Widget foto = Portada(url: url, lado: lado - 8, circulo: true, icono: Icons.bookmark_rounded);
    if (apagado) {
      foto = ColorFiltered(
        colorFilter: const ColorFilter.matrix([
          0.33, 0.33, 0.33, 0, 0, 0.33, 0.33, 0.33, 0, 0, 0.33, 0.33, 0.33, 0, 0, 0, 0, 0, 0.6, 0,
        ]),
        child: foto,
      );
    }
    return Container(
      width: lado,
      height: lado,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: anillo, width: 2)),
      child: Container(
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(shape: BoxShape.circle, color: C.fondo),
        child: foto,
      ),
    );
  }
}

// ============================================================ la fila del perfil

/// Las destacadas de [usuario] como círculos bajo el encabezado del perfil. Sin destacadas que enseñar
/// (o sin el servidor actualizado) no ocupa nada.
class FilaDestacadas extends StatefulWidget {
  const FilaDestacadas({super.key, required this.usuario, this.propio = false, this.color, this.api, this.historiasApi, this.datos});

  final String usuario;
  final bool propio;
  final Color? color;

  /// Para las pruebas: la API y/o lo ya cargado.
  final DestacadasApi? api;
  final HistoriasApi? historiasApi;
  final DestacadasPerfil? datos;

  @override
  State<FilaDestacadas> createState() => FilaDestacadasState();
}

class FilaDestacadasState extends State<FilaDestacadas> {
  DestacadasApi? _api;
  late DestacadasPerfil? datos = widget.datos;
  bool _pedido = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_pedido) return;
    _pedido = true;
    _api = widget.api ?? destacadasApiDe(context);
    if (datos == null) unawaited(cargar());
  }

  Future<void> cargar() async {
    final api = _api;
    if (api == null || widget.usuario.isEmpty) return;
    try {
      final d = await api.de(widget.usuario);
      if (mounted) setState(() => datos = d);
    } catch (_) {
      // sin red: el perfil se ve como siempre
    }
  }

  void _poner(DestacadasPerfil? d) {
    if (d != null && mounted) setState(() => datos = d);
  }

  AccionesDestacada _acciones() {
    final api = _api;
    if (api == null) return const AccionesDestacada();
    final d = datos;
    if (d != null && d.esMio) {
      return AccionesDestacada(
        quitar: (g, h) async {
          _poner(await api.quitar(g.clave, h.id));
          return true;
        },
        portada: (g, h) async {
          _poner(await api.portada(g.clave, h.id));
          return true;
        },
      );
    }
    return AccionesDestacada(reportar: (h) => api.reportar(h.id));
  }

  Future<void> _abrir(Destacada c) async {
    final d = datos;
    if (d == null) return;
    if (c.vacia) {
      if (d.esMio) await _editar(c);
      return;
    }
    final grupos = d.grupos();
    final i = grupos.indexWhere((g) => g.clave == c.id);
    final h = widget.historiasApi ?? historiasApiDe(context) ?? HistoriasApi((_, _) async => null);
    await abrirHistorias(context, grupos: grupos, grupo: i < 0 ? 0 : i, api: h, destacadas: _acciones());
  }

  Future<void> _editar(Destacada c) async {
    final api = _api;
    if (api == null) return;
    final r = await _hoja<DestacadasPerfil>(
        context,
        _HojaEditar(
          api: api,
          destacada: c,
          usuario: widget.usuario,
          historiasApi: widget.historiasApi ?? historiasApiDe(context),
          activas: datos?.activas ?? true,
        ));
    if (r != null) {
      _poner(r);
    } else {
      unawaited(cargar());
    }
  }

  Future<void> _nueva() async {
    final api = _api;
    if (api == null) return;
    if (!Premium.i.activo) return invitarDestacadas(context);
    final r = await _hoja<DestacadasPerfil>(
        context, _HojaNueva(api: api, usuario: widget.usuario, historiasApi: widget.historiasApi ?? historiasApiDe(context)));
    _poner(r);
  }

  @override
  Widget build(BuildContext context) {
    final d = datos;
    if (d == null) return const SizedBox.shrink();
    final propio = d.esMio;
    final cols = d.visibles;
    final crear = propio && d.activas && cols.length < d.maximo;
    if (cols.isEmpty && !(propio && d.activas)) return const SizedBox.shrink();
    final tono = widget.color ?? C.acento;
    final apagadas = propio && !d.activas;
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, Esp.l, 0, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          height: 98,
          child: ListView(
            key: const ValueKey('fila_destacadas'),
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: Esp.lado),
            children: [
              if (crear)
                _Burbuja(
                  etiqueta: 'Nueva',
                  semantica: 'Crear una destacada',
                  alPulsar: _nueva,
                  circulo: Container(
                    width: 66,
                    height: 66,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: C.superficie2,
                      border: Border.all(color: C.texto3, width: 1.4),
                    ),
                    child: const Icon(Icons.add_rounded, size: 30, color: C.texto),
                  ),
                ),
              for (final c in cols)
                _Burbuja(
                  etiqueta: c.nombre,
                  semantica: 'Destacada ${c.nombre}${c.vacia ? ', vacía' : ''}${apagadas ? ', oculta' : ''}',
                  alPulsar: () => _abrir(c),
                  alMantener: propio ? () => _editar(c) : null,
                  circulo: Stack(clipBehavior: Clip.none, children: [
                    _Circulo(destacada: c, lado: 66, anillo: apagadas ? C.texto3 : Color.lerp(tono, _oro, 0.45)!, apagado: apagadas),
                    if (apagadas)
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: CircleAvatar(radius: 10, backgroundColor: C.superficie2, child: Icon(Icons.lock_rounded, size: 12, color: C.texto2)),
                      ),
                  ]),
                ),
            ],
          ),
        ),
        if (apagadas)
          const Padding(
            padding: EdgeInsets.fromLTRB(Esp.lado, 6, Esp.lado, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Tus destacadas están ocultas para los demás. No se borraron: vuelven solas si donas de nuevo.',
                  style: estiloDetalle),
              AvisoDonar(),
            ]),
          )
        else if (propio && cols.isNotEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(Esp.lado, 2, Esp.lado, 0),
            child: Text('Mantén pulsada una destacada para editarla.', style: estiloDetalle),
          ),
      ]),
    );
  }
}

class _Burbuja extends StatelessWidget {
  const _Burbuja({required this.etiqueta, required this.semantica, required this.circulo, required this.alPulsar, this.alMantener});
  final String etiqueta;
  final String semantica;
  final Widget circulo;
  final VoidCallback alPulsar;
  final VoidCallback? alMantener;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: semantica,
        onLongPressHint: alMantener == null ? null : 'Editar',
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: alPulsar,
          onLongPress: alMantener,
          child: SizedBox(
            width: 80,
            child: Column(children: [
              circulo,
              const SizedBox(height: 6),
              Text(etiqueta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: C.texto)),
            ]),
          ),
        ),
      );
}

// ============================================================ crear y editar (en mi perfil)

/// Las historias de 24 h que tengo ahora, para elegir cuáles guardar.
class _MisHistorias extends StatelessWidget {
  const _MisHistorias({required this.historias, required this.marcadas, required this.alTocar, this.activo = true});
  final List<Historia> historias;
  final Set<int> marcadas;
  final ValueChanged<Historia> alTocar;
  final bool activo;

  @override
  Widget build(BuildContext context) {
    if (historias.isEmpty) {
      return const Text('Ahora no tienes historias. Publica una y destácala desde el visor (botón «Destacar»).',
          style: estiloDetalle);
    }
    return SizedBox(
      height: 112,
      child: ListView(scrollDirection: Axis.horizontal, children: [
        for (final h in historias)
          Semantics(
            button: true,
            selected: marcadas.contains(h.id),
            label: 'Historia con ${h.cancion.titulo}',
            excludeSemantics: true,
            child: GestureDetector(
              onTap: activo ? () => alTocar(h) : null,
              child: Container(
                width: 64,
                margin: const EdgeInsets.only(right: 10),
                child: Stack(children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Portada(url: h.cancion.miniatura, lado: 64, alto: 112, radio: 12, icono: Icons.music_note_rounded),
                  ),
                  Positioned(
                    right: 4,
                    top: 4,
                    child: Icon(marcadas.contains(h.id) ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                        color: marcadas.contains(h.id) ? _oro : Colors.white, size: 20,
                        shadows: const [Shadow(color: Colors.black54, blurRadius: 4)]),
                  ),
                ]),
              ),
            ),
          ),
      ]),
    );
  }
}

Future<List<Historia>> _historiasDeHoy(HistoriasApi? api, String usuario) async {
  if (api == null || usuario.isEmpty) return const [];
  try {
    return (await api.de(usuario))?.historias ?? const [];
  } catch (_) {
    return const [];
  }
}

class _HojaNueva extends StatefulWidget {
  const _HojaNueva({required this.api, required this.usuario, this.historiasApi});
  final DestacadasApi api;
  final String usuario;
  final HistoriasApi? historiasApi;

  @override
  State<_HojaNueva> createState() => _HojaNuevaState();
}

class _HojaNuevaState extends State<_HojaNueva> {
  final _nombre = TextEditingController();
  List<Historia> _hoy = const [];
  final Set<int> _elegidas = {};
  bool _ocupado = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _historiasDeHoy(widget.historiasApi, widget.usuario).then((l) {
      if (mounted) setState(() => _hoy = l);
    });
  }

  @override
  void dispose() {
    _nombre.dispose();
    super.dispose();
  }

  Future<void> _crear() async {
    final n = Destacada.limpiarNombre(_nombre.text);
    if (n.isEmpty) return setState(() => _error = 'Ponle un nombre a tu destacada.');
    setState(() {
      _ocupado = true;
      _error = null;
    });
    try {
      final orden = [for (final h in _hoy) if (_elegidas.contains(h.id)) h.id];
      var r = await widget.api.crear(n, historia: orden.isEmpty ? null : orden.first);
      final id = r?.creada;
      if (id != null) {
        for (final h in orden.skip(1)) {
          r = await widget.api.anadir(id, h) ?? r;
        }
      }
      if (mounted) Navigator.of(context).pop(r);
    } catch (e) {
      if (mounted) setState(() => _error = Social.error(e));
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(Esp.lado, 0, Esp.lado, Esp.l),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _asa(),
              const Text('Nueva destacada', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
              const SizedBox(height: 12),
              TextField(
                controller: _nombre,
                autofocus: true,
                maxLength: Destacada.maxNombre,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: 'Nombre',
                  hintText: 'Viajes, Verano, Conciertos…',
                  filled: true,
                  fillColor: C.superficie2,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                ),
              ),
              const Text('Elige historias de hoy', style: TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              _MisHistorias(
                historias: _hoy,
                marcadas: _elegidas,
                activo: !_ocupado,
                alTocar: (h) => setState(() => _elegidas.contains(h.id) ? _elegidas.remove(h.id) : _elegidas.add(h.id)),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(_error!, style: const TextStyle(color: C.error, fontWeight: FontWeight.w700)),
                ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _ocupado ? null : _crear,
                icon: const Icon(Icons.bookmark_add_rounded),
                label: const Text('Crear destacada'),
                style: FilledButton.styleFrom(
                    backgroundColor: _oro,
                    foregroundColor: Colors.black,
                    minimumSize: const Size.fromHeight(50),
                    shape: const StadiumBorder(),
                    textStyle: const TextStyle(fontWeight: FontWeight.w900)),
              ),
            ]),
          ),
        ),
      );
}

/// Editar una destacada mía: nombre, portada, añadir de hoy, quitar y borrar.
class _HojaEditar extends StatefulWidget {
  const _HojaEditar(
      {required this.api, required this.destacada, required this.usuario, required this.activas, this.historiasApi});
  final DestacadasApi api;
  final Destacada destacada;
  final String usuario;
  final bool activas;
  final HistoriasApi? historiasApi;

  @override
  State<_HojaEditar> createState() => _HojaEditarState();
}

class _HojaEditarState extends State<_HojaEditar> {
  late Destacada _d = widget.destacada;
  late final _nombre = TextEditingController(text: widget.destacada.nombre);
  DestacadasPerfil? _ultimo;
  List<Historia> _hoy = const [];
  bool _ocupado = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.activas) {
      _historiasDeHoy(widget.historiasApi, widget.usuario).then((l) {
        if (mounted) setState(() => _hoy = l);
      });
    }
  }

  @override
  void dispose() {
    _nombre.dispose();
    super.dispose();
  }

  Future<void> _hacer(Future<DestacadasPerfil?> Function() accion, {bool cerrar = false}) async {
    if (_ocupado) return;
    setState(() {
      _ocupado = true;
      _error = null;
    });
    try {
      final r = await accion();
      if (!mounted) return;
      if (r != null) {
        _ultimo = r;
        final nueva = r.colecciones.where((c) => c.id == _d.id).firstOrNull;
        if (nueva != null) setState(() => _d = nueva);
      }
      if (cerrar) Navigator.of(context).pop(_ultimo);
    } catch (e) {
      if (mounted) setState(() => _error = Social.error(e));
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Future<void> _borrar() async {
    final si = await confirmar(context, '¿Borrar «${_d.nombre}»?',
        'Desaparece de tu perfil con todas sus historias. No se puede deshacer.');
    if (!si || !mounted) return;
    await _hacer(() => widget.api.borrar(_d.id), cerrar: true);
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    final activas = widget.activas;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (hecho, _) {
        if (!hecho) Navigator.of(context).pop(_ultimo);
      },
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(Esp.lado, 0, Esp.lado, Esp.l),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _asa(),
              Row(children: [
                _Circulo(destacada: d, lado: 46, anillo: _oro),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(d.nombre, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
                ),
                TextButton(onPressed: () => Navigator.of(context).pop(_ultimo), child: const Text('Listo')),
              ]),
              if (d.retiradas > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                      d.retiradas == 1
                          ? 'El equipo de Caudal retiró 1 historia de esta destacada: ya no se ve.'
                          : 'El equipo de Caudal retiró ${d.retiradas} historias de esta destacada: ya no se ven.',
                      style: estiloDetalle),
                ),
              if (!activas)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text('Está oculta porque ya no tienes beneficios de donador. Puedes quitar historias o borrarla; '
                      'para cambiar el nombre o añadir, vuelve a donar.', style: estiloDetalle),
                ),
              if (activas) ...[
                const SizedBox(height: 14),
                Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _nombre,
                      maxLength: Destacada.maxNombre,
                      enabled: !_ocupado,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(
                        labelText: 'Nombre',
                        counterText: '',
                        filled: true,
                        fillColor: C.superficie2,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonal(
                    onPressed: _ocupado ? null : () => _hacer(() => widget.api.renombrar(d.id, _nombre.text)),
                    child: const Text('Guardar'),
                  ),
                ]),
              ],
              const SizedBox(height: 16),
              Text(d.vacia ? 'Todavía no tiene historias' : 'Sus historias', style: const TextStyle(fontWeight: FontWeight.w800)),
              if (!d.vacia) ...[
                const SizedBox(height: 4),
                Text(activas ? 'Toca una para ponerla de portada; la ✕ la quita.' : 'La ✕ quita una historia.',
                    style: estiloDetalle),
                const SizedBox(height: 8),
                SizedBox(
                  height: 120,
                  child: ListView(scrollDirection: Axis.horizontal, children: [
                    for (final h in d.historias)
                      _MiniaturaEditable(
                        historia: h,
                        portada: d.portada?.id == h.id,
                        alPortada: activas && !_ocupado ? () => _hacer(() => widget.api.portada(d.id, h.id)) : null,
                        alQuitar: _ocupado ? null : () => _hacer(() => widget.api.quitar(d.id, h.id)),
                      ),
                  ]),
                ),
              ],
              if (activas) ...[
                const SizedBox(height: 16),
                const Text('Añadir de tus historias de hoy', style: TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                _MisHistorias(
                  historias: _hoy,
                  marcadas: {for (final h in _hoy) if (d.tiene(h.id)) h.id},
                  activo: !_ocupado,
                  alTocar: (h) {
                    final dentro = d.historias.where((x) => x.original == h.id).firstOrNull;
                    _hacer(() => dentro != null ? widget.api.quitar(d.id, dentro.id) : widget.api.anadir(d.id, h.id));
                  },
                ),
              ],
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(_error!, style: const TextStyle(color: C.error, fontWeight: FontWeight.w700)),
                ),
              const SizedBox(height: 18),
              OutlinedButton.icon(
                onPressed: _ocupado ? null : _borrar,
                icon: const Icon(Icons.delete_outline_rounded),
                label: const Text('Borrar destacada'),
                style: OutlinedButton.styleFrom(
                    foregroundColor: C.error, side: BorderSide(color: C.error.withValues(alpha: 0.5)), shape: const StadiumBorder()),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _MiniaturaEditable extends StatelessWidget {
  const _MiniaturaEditable({required this.historia, required this.portada, this.alPortada, this.alQuitar});
  final Historia historia;
  final bool portada;
  final VoidCallback? alPortada;
  final VoidCallback? alQuitar;

  @override
  Widget build(BuildContext context) => Container(
        width: 68,
        margin: const EdgeInsets.only(right: 10),
        child: Stack(children: [
          Semantics(
            button: alPortada != null,
            selected: portada,
            label: 'Historia con ${historia.cancion.titulo}${portada ? ', es la portada' : ''}',
            excludeSemantics: true,
            child: GestureDetector(
              onTap: alPortada,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(color: portada ? _oroClaro : Colors.transparent, width: 2),
                ),
                child: Portada(url: historia.cancion.miniatura, lado: 64, alto: 114, radio: 11, icono: Icons.music_note_rounded),
              ),
            ),
          ),
          if (portada)
            Positioned(
              left: 4,
              bottom: 4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(8)),
                child: const Text('Portada', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: _oroClaro)),
              ),
            ),
          if (alQuitar != null)
            Positioned(
              right: 0,
              top: 0,
              child: Semantics(
                button: true,
                label: 'Quitar esta historia',
                excludeSemantics: true,
                child: GestureDetector(
                  onTap: alQuitar,
                  child: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.65), shape: BoxShape.circle),
                    child: const Icon(Icons.close_rounded, size: 15, color: Colors.white),
                  ),
                ),
              ),
            ),
        ]),
      );
}
