import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../nucleo/catalogo.dart';
import '../../nucleo/fiesta.dart';
import '../../nucleo/fiesta_invitado.dart';
import '../../nucleo/modos_escucha.dart';
import '../../nucleo/ritmo.dart';
import '../comunes.dart';
import '../servicios.dart';
import '../tema.dart';

/// Unirse desde la app a la fiesta de un amigo: con su código (o su enlace) se piden canciones
/// —de la búsqueda o de tus me gusta, con el ritmo que ya midió tu teléfono—, se vota y se ve qué suena.
class FiestaInvitadoPagina extends StatefulWidget {
  const FiestaInvitadoPagina({super.key, this.codigoInicial = '', this.crear, this.buscar, this.miMusica});

  final String codigoInicial;

  /// Para las pruebas: cómo se crea el invitado, cómo se busca y de dónde sale «tu música».
  final Future<FiestaInvitado> Function(String codigo, String nombre)? crear;
  final Future<List<Json>> Function(String texto)? buscar;
  final Future<List<Json>> Function()? miMusica;

  static Future<void> abrir(BuildContext context, {String codigo = ''}) => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => FiestaInvitadoPagina(codigoInicial: codigo)));

  @override
  State<FiestaInvitadoPagina> createState() => _FiestaInvitadoPaginaState();
}

class _FiestaInvitadoPaginaState extends State<FiestaInvitadoPagina> {
  late final _codigo = TextEditingController(text: widget.codigoInicial);
  final _nombre = TextEditingController();
  final _busqueda = TextEditingController();
  FiestaInvitado? _fiesta;
  bool _entrando = false;
  String? _error;
  List<Json> _resultados = const [];
  bool _buscando = false;
  bool _deMiMusica = false;
  int _turno = 0;
  Timer? _espera;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      try {
        final n = Caudal.leer(context).cuenta.nombre;
        if (_nombre.text.isEmpty && n.trim().isNotEmpty) _nombre.text = n.trim();
      } catch (_) {}
    });
  }

  @override
  void dispose() {
    _espera?.cancel();
    _fiesta?.dispose();
    _codigo.dispose();
    _nombre.dispose();
    _busqueda.dispose();
    super.dispose();
  }

  Future<FiestaInvitado> _crearDeVerdad(String codigo, String nombre) async {
    final prefs = await SharedPreferences.getInstance();
    var token = prefs.getString('fiesta_token');
    if (!tokenFiestaValido(token)) {
      token = nuevoTokenFiesta();
      await prefs.setString('fiesta_token', token);
    }
    Map<String, AnalisisRitmo> ritmos = const {};
    if (!mounted) throw const ErrorFiesta('Se cerró la pantalla.');
    final s = Caudal.leer(context);
    try {
      ritmos = await ModosEscucha.ritmosGuardados(s.coleccion);
    } catch (_) {}
    return FiestaInvitado(codigo: codigo, token: token!, nombre: nombre,
        ritmoDe: (p) => ritmos['${p['clave'] ?? 'yt:${p['video_id']}'}']);
  }

  Future<void> _entrar() async {
    final codigo = normalizarCodigoFiesta(_codigo.text);
    if (codigo.isEmpty) {
      setState(() => _error = 'El código son 6 letras o números (sin 0, O, 1 ni I).');
      return;
    }
    setState(() {
      _entrando = true;
      _error = null;
    });
    try {
      final f = await (widget.crear ?? _crearDeVerdad)(codigo, _nombre.text.trim());
      await f.entrar();
      if (!mounted) {
        f.dispose();
        return;
      }
      setState(() => _fiesta = f);
      if (_deMiMusica) unawaited(_cargarMiMusica());
    } on ErrorFiesta catch (e) {
      _error = e.mensaje;
    } catch (_) {
      _error = 'No pudimos entrar. Revisa tu internet y vuelve a probar.';
    }
    if (mounted) setState(() => _entrando = false);
  }

  void _escribiendo(String t) {
    _espera?.cancel();
    _espera = Timer(const Duration(milliseconds: 450), () => _buscar(t));
  }

  Future<void> _buscar(String t) async {
    final q = t.trim();
    final turno = ++_turno;
    if (q.length < 2) {
      setState(() => _resultados = const []);
      return;
    }
    setState(() => _buscando = true);
    try {
      final r = await (widget.buscar ?? (x) => Catalogo.buscar(x, filtro: 'canciones', limite: 15))(q);
      if (turno != _turno || !mounted) return;
      setState(() => _resultados = [for (final p in r) if ('${p['video_id'] ?? ''}'.length == 11) p]);
    } catch (_) {
      if (turno == _turno && mounted) setState(() => _resultados = const []);
    }
    if (turno == _turno && mounted) setState(() => _buscando = false);
  }

  Future<void> _cargarMiMusica() async {
    final turno = ++_turno;
    setState(() => _buscando = true);
    try {
      final r = await (widget.miMusica ?? () => Caudal.leer(context).coleccion.meGustaRecientes(200))();
      if (turno != _turno || !mounted) return;
      setState(() => _resultados = [for (final p in r) if ('${p['video_id'] ?? ''}'.length == 11) p]);
    } catch (_) {
      if (turno == _turno && mounted) setState(() => _resultados = const []);
    }
    if (turno == _turno && mounted) setState(() => _buscando = false);
  }

  Future<void> _pedir(Json p) async {
    final f = _fiesta;
    if (f == null) return;
    final ok = await f.pedir(p);
    if (!mounted) return;
    final aviso = ok
        ? (f.estado?.aprobar == true ? 'Pedida: espera que el anfitrión la apruebe.' : '¡Pedida! Vótala para que suene antes.')
        : (f.error ?? 'No se pudo pedir. Vuelve a probar.');
    try {
      Caudal.leer(context).avisar(aviso);
    } catch (_) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(aviso)));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: C.fondo,
        appBar: AppBar(title: const Text('Fiesta de un amigo'), backgroundColor: C.fondo),
        body: _fiesta == null ? _entrada() : ListenableBuilder(listenable: _fiesta!, builder: (_, _) => _vista(_fiesta!)),
      );

  Widget _entrada() => ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          const Text('Escribe el código que se ve en la pantalla de quien hace la fiesta (o pega su enlace). '
              'Podrás pedir canciones y votar cuál suena después.', style: estiloSecundario),
          const SizedBox(height: 18),
          TextField(
            controller: _codigo,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(labelText: 'Código de la fiesta', hintText: 'ABC 234', border: OutlineInputBorder()),
            onSubmitted: (_) => _entrar(),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _nombre,
            maxLength: 30,
            decoration: const InputDecoration(labelText: 'Tu nombre (lo ven los demás)', border: OutlineInputBorder(), counterText: ''),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _entrando ? null : _entrar,
            icon: const Icon(Icons.celebration_rounded),
            label: Text(_entrando ? 'Entrando…' : 'Entrar a la fiesta'),
          ),
          if (_error != null)
            Padding(padding: const EdgeInsets.only(top: 14), child: Text(_error!, style: const TextStyle(color: C.error))),
        ],
      );

  Widget _vista(FiestaInvitado f) {
    final e = f.estado;
    if (f.terminada || e == null || !e.abierta) {
      return Vacio(
        icono: Icons.nightlife_rounded,
        titulo: 'La fiesta terminó',
        texto: e?.caducada == true ? 'Pasaron sus 12 horas. ¡Gracias por la música!' : 'El anfitrión cerró la fiesta. ¡Gracias por la música!',
        textoAccion: 'Volver',
        alAccion: () => Navigator.of(context).maybePop(),
      );
    }
    final puede = (quedanPorPedir(e) ?? 1) > 0 && e.rechazos < 3;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
      children: [
        Text(e.nombre, style: estiloTituloPagina),
        const SizedBox(height: 2),
        Text(
            [
              'Código ${codigoVisible(e.codigo)}',
              e.invitados == 1 ? '1 persona' : '${e.invitados} personas',
              f.conectado ? 'en vivo' : 'conectando…',
            ].join(' · '),
            style: estiloSecundario),
        const SizedBox(height: 12),
        _suena(e.sonando),
        const SizedBox(height: 10),
        Text(textoQuedan(e), style: const TextStyle(fontWeight: FontWeight.w700)),
        if (e.aprobar)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text('El anfitrión aprueba cada pedido antes de que entre a la cola.', style: estiloSecundario),
          ),
        if (f.error != null)
          Padding(padding: const EdgeInsets.only(top: 8), child: Text(f.error!, style: const TextStyle(color: C.error))),
        const SizedBox(height: 14),
        // ---- pedir
        Row(children: [
          Pildora(texto: 'Buscar', activa: !_deMiMusica, alPulsar: () {
            setState(() {
              _deMiMusica = false;
              _resultados = const [];
            });
            if (_busqueda.text.trim().length >= 2) _buscar(_busqueda.text);
          }),
          const SizedBox(width: 8),
          Pildora(texto: 'Mis me gusta', activa: _deMiMusica, alPulsar: () {
            setState(() => _deMiMusica = true);
            _cargarMiMusica();
          }),
        ]),
        const SizedBox(height: 8),
        if (!_deMiMusica)
          TextField(
            controller: _busqueda,
            onChanged: _escribiendo,
            onSubmitted: _buscar,
            textInputAction: TextInputAction.search,
            decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search_rounded), hintText: 'Busca una canción para pedirla', border: OutlineInputBorder()),
          ),
        if (_buscando) const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator())),
        for (final p in _resultados.take(30)) _filaResultado(f, e, p, puede),
        // ---- mis pedidos
        if (e.misPedidos.isNotEmpty) ...[
          const SizedBox(height: 16),
          const Text('Tus pedidos', style: estiloTituloSeccion),
          const SizedBox(height: 6),
          for (final c in e.misPedidos)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Portada(url: c.miniatura, lado: 44, radio: 8),
              title: Text(c.titulo, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(textoPedido(c), style: TextStyle(color: c.esperando ? C.texto2 : C.error)),
            ),
        ],
        // ---- la cola
        const SizedBox(height: 16),
        Text(e.ordenDj ? 'Siguientes (ordenadas por el DJ)' : 'Siguientes', style: estiloTituloSeccion),
        const SizedBox(height: 6),
        if (e.cola.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 14),
            child: Text('La cola está vacía. ¡Pide la primera!', style: estiloSecundario, textAlign: TextAlign.center),
          )
        else
          for (final (i, c) in e.cola.indexed) _filaCola(f, i, c),
        const SizedBox(height: 20),
        OutlinedButton.icon(
          onPressed: () async {
            await f.salir();
            if (mounted) Navigator.of(context).maybePop();
          },
          icon: const Icon(Icons.logout_rounded),
          label: const Text('Salir de la fiesta'),
        ),
      ],
    );
  }

  Widget _suena(SonandoFiesta? s) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          gradient: LinearGradient(colors: [C.violeta.withValues(alpha: 0.35), C.superficie]),
        ),
        child: Row(children: [
          Portada(url: s?.miniatura ?? '', lado: 52, radio: 10),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s == null ? 'AHORA SUENA' : (s.pausa ? 'EN PAUSA' : 'AHORA SUENA'),
                  style: TextStyle(color: C.acento, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1)),
              Text(s == null ? 'Todavía no suena nada' : (s.titulo.isEmpty ? 'Sin título' : s.titulo),
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800)),
              if (s != null && (s.artista.isNotEmpty || s.nombre.isNotEmpty))
                Text([s.artista, if (s.nombre.isNotEmpty) 'la pidió ${s.nombre}'].where((t) => t.isNotEmpty).join(' · '),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
            ]),
          ),
        ]),
      );

  Widget _filaResultado(FiestaInvitado f, EstadoFiesta e, Json p, bool puede) {
    final vid = '${p['video_id']}';
    final esta = yaPedida(e, vid);
    final pidiendo = f.pidiendo.contains(vid);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Portada(url: '${p['miniatura'] ?? ''}', lado: 44, radio: 8),
      title: Text('${p['titulo'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text('${p['artista'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
      trailing: FilledButton.tonal(
        onPressed: esta || pidiendo || !puede ? null : () => _pedir(p),
        child: Text(esta ? 'Ya está' : (pidiendo ? 'Pidiendo…' : 'Pedir')),
      ),
    );
  }

  Widget _filaCola(FiestaInvitado f, int i, CancionFiesta c) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(children: [
          SizedBox(width: 24, child: Text('${i + 1}', textAlign: TextAlign.center, style: estiloDetalle)),
          Portada(url: c.miniatura, lado: 44, radio: 8),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(c.titulo, maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloTituloFila),
              Text([if (c.artista.isNotEmpty) c.artista, if (c.mia) 'tuya' else 'pedida por ${c.quien}'].join(' · '),
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSubTarjeta),
            ]),
          ),
          TextButton.icon(
            onPressed: f.votando.contains(c.id) ? null : () => f.votar(c, !c.vote),
            icon: Icon(c.vote ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                color: c.vote ? C.acento : null, semanticLabel: c.vote ? 'Quitar mi voto' : 'Votar'),
            label: Text('${c.votos}'),
          ),
        ]),
      );
}
