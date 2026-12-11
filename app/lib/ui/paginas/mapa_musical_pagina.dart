import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show Ticker;

import '../../nucleo/coleccion.dart' show Json;
import '../../nucleo/juegos_musicales.dart' show CancionJuego;
import '../../nucleo/lista_tu_dia.dart' show DiaColeccion, LugarClima;
import '../../nucleo/mapa_musical.dart';
import '../comunes.dart';
import '../servicios.dart';
import '../tarjeta_tu_dia.dart' show elegirLugarClima;
import '../tema.dart';

/// «Mapa musical»: lo más escuchado esta semana en las ciudades de tu país, dibujado como un mapa de
/// noche donde cada ciudad es una luz que late al ritmo de su gente. Para sumar tus escuchas hace falta
/// decir que sí («Sumar mis escuchas al mapa de mi ciudad»), y se puede quitar cuando quieras.

/// El color de las ciudades: la luz de farol de una ciudad vista de noche.
const _luz = Color(0xFFFFB547);
const _cielo = Color(0xFF0A0F1A);

class MapaMusicalPagina extends StatefulWidget {
  const MapaMusicalPagina({super.key, this.api, this.lugar, this.elegirLugar, this.ubicar, this.reproducir,
      this.region, this.animar = true});

  /// Todo lo de abajo se cambia en las pruebas; si falta, se usa lo de la app.
  final MapaApi? api;

  /// La ciudad de «Tu día» (la que escribiste o la capital de tu país). Null = no hay.
  final Future<LugarClima?> Function()? lugar;

  /// «¿Dónde estás?» de «Tu día». Devuelve si cambió algo.
  final Future<bool> Function(BuildContext context)? elegirLugar;
  final Future<LugarMapa?> Function(LugarClima l)? ubicar;
  final void Function(List<Json> pistas, int inicio, String titulo)? reproducir;

  /// El país del catálogo (para enseñar algo aunque no sumes).
  final String? region;
  final bool animar;

  @override
  State<MapaMusicalPagina> createState() => _MapaMusicalPaginaState();
}

class _MapaMusicalPaginaState extends State<MapaMusicalPagina> {
  MapaApi? _api;
  bool _sinCuenta = false;
  EstadoMapa _estado = const EstadoMapa();
  VistaPais? _vista;
  String? _pais;
  LugarClima? _tuDia;
  bool _cargando = true;
  bool _ocupado = false;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_api != null || _sinCuenta) return;
    _api = widget.api;
    if (_api == null) {
      try {
        final s = Caudal.leer(context).cuenta.sesion;
        if (s != null && s.acceso.isNotEmpty) _api = MapaApi.de(s);
      } catch (_) {}
    }
    if (_api == null) {
      _sinCuenta = true;
      _cargando = false;
    } else {
      _cargar();
    }
  }

  String get _region {
    if (widget.region != null) return widget.region!.toUpperCase();
    try {
      return Caudal.leer(context).ajustes.texto('region').toUpperCase();
    } catch (_) {
      return '';
    }
  }

  Future<LugarClima?> _leerTuDia() async {
    try {
      if (widget.lugar != null) return await widget.lugar!();
      final s = Caudal.leer(context);
      return await DiaColeccion.lugar(s.coleccion, s.ajustes.texto('region'));
    } catch (_) {
      return null;
    }
  }

  Future<void> _cargar({String? pais}) async {
    final api = _api;
    if (api == null) return;
    setState(() {
      _cargando = _vista == null;
      _error = null;
    });
    try {
      final estado = await api.estado();
      final pedir = pais ?? _pais ?? estado.ciudad?.pais ?? (RegExp(r'^[A-Z]{2}$').hasMatch(_region) ? _region : null);
      final vista = await api.pais(pedir);
      final tuDia = await _leerTuDia();
      if (!mounted) return;
      setState(() {
        _estado = estado;
        _vista = vista;
        _pais = vista.pais ?? pedir;
        _tuDia = tuDia;
        _cargando = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is ErrorMapa ? e.mensaje : 'Algo falló. Vuelve a intentarlo.';
        _cargando = false;
      });
    }
  }

  void _avisar(String t) {
    try {
      Caudal.leer(context).avisar(t);
    } catch (_) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t)));
    }
  }

  void _sonar(List<CancionJuego> canciones, int inicio, String titulo) {
    if (canciones.isEmpty) return;
    final pistas = pistasDe(canciones);
    if (widget.reproducir != null) {
      widget.reproducir!(pistas, inicio, titulo);
      return;
    }
    try {
      Caudal.leer(context).reproductor.reproducirLista(pistas, inicio: inicio,
          contexto: {'tipo': 'mix', 'id': 'mapa_musical', 'titulo': titulo});
    } catch (_) {}
  }

  // ---------------------------------------------------------------- sumar / quitar

  Future<void> _sumar({bool cambiar = false}) async {
    if (_ocupado) return;
    var lugar = cambiar ? null : await _leerTuDia();
    if (!mounted) return;
    if (lugar == null) {
      final elegido = await (widget.elegirLugar ?? (c) => elegirLugarClima(c, Caudal.leer(c).coleccion))(context);
      if (!elegido || !mounted) return;
      lugar = await _leerTuDia();
      if (lugar == null || !mounted) return;
    }
    final r = await _pedirPermiso(lugar);
    if (!mounted) return;
    if (r == _Respuesta.otra) return _sumar(cambiar: true);
    if (r != _Respuesta.si) return;
    setState(() => _ocupado = true);
    try {
      final l = await (widget.ubicar ?? UbicarCiudad.desde)(lugar);
      if (l == null) {
        _avisar('No pudimos ubicar ${lugar.nombre}. Revisa tu internet o elige una ciudad más grande cerca de ti.');
        return;
      }
      final estado = await _api!.sumar(l);
      if (!mounted) return;
      setState(() => _estado = estado);
      _avisar('Tus escuchas ya suman en ${l.nombre}');
      await _cargar(pais: l.pais);
    } catch (e) {
      _avisar(e is ErrorMapa ? e.mensaje : 'No se pudo guardar tu ciudad. Inténtalo otra vez.');
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Future<_Respuesta?> _pedirPermiso(LugarClima l) => showModalBottomSheet<_Respuesta>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: C.superficie,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
        builder: (h) => _HojaPermiso(ciudad: l.nombre, detalle: l.detalle),
      );

  Future<void> _quitar() async {
    if (_ocupado) return;
    final ok = await confirmar(context, '¿Quitar tu ciudad del mapa?',
        'Tus escuchas dejarán de sumar y tu ciudad se borrará del servidor de Caudal. Puedes volver a sumarte cuando quieras.',
        si: 'Quitar');
    if (!ok || !mounted) return;
    setState(() => _ocupado = true);
    try {
      final estado = await _api!.quitar();
      if (!mounted) return;
      setState(() => _estado = estado);
      _avisar('Tu ciudad se quitó del mapa');
      await _cargar();
    } catch (e) {
      _avisar(e is ErrorMapa ? e.mensaje : 'No se pudo quitar tu ciudad. Inténtalo otra vez.');
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Future<void> _abrirCiudad(int id, String nombre) async {
    final api = _api;
    if (api == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: C.superficie,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (h) => HojaCiudadMapa(cargar: () => api.ciudad(id), nombre: nombre, sonar: _sonar),
    );
  }

  // ---------------------------------------------------------------- pantalla

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: C.fondoVivo,
      appBar: AppBar(title: const Text('Mapa musical')),
      body: _cuerpo(),
    );
  }

  Widget _cuerpo() {
    if (_sinCuenta) {
      return const Vacio(
          icono: Icons.travel_explore_rounded,
          titulo: 'Entra con tu cuenta',
          texto: 'El mapa musical muestra lo que más suena en las ciudades de tu país. Para verlo, entra con tu cuenta de Caudal.');
    }
    if (_cargando) return const Center(child: CircularProgressIndicator());
    if (_error != null && _vista == null) {
      return Vacio(icono: Icons.cloud_off_rounded, titulo: 'No se pudo abrir el mapa', texto: _error!, error: true,
          alAccion: _cargar);
    }
    final v = _vista ?? const VistaPais();
    final mia = _estado.ciudad;
    final cambio = _estado.activo && _tuDia != null && mia != null &&
        _tuDia!.nombre.trim().toLowerCase() != mia.nombre.trim().toLowerCase();
    return RefreshIndicator(
      onRefresh: _cargar,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          if (v.paises.length > 1 || (v.pais != null && !v.paises.any((p) => p.pais == v.pais) && v.paises.isNotEmpty))
            SizedBox(
              height: 46,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(Esp.lado, 4, Esp.lado, 4),
                children: [
                  for (final p in v.paises)
                    Pildora(texto: p.nombre, activa: p.pais == v.pais, alPulsar: () {
                      _pais = p.pais;
                      _cargar(pais: p.pais);
                    }),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(Esp.lado, 8, Esp.lado, 0),
            child: _MapaNoche(vista: v, animar: widget.animar, alTocar: (c) => _abrirCiudad(c.id, c.nombre)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.l, Esp.lado, 0),
            child: _TarjetaSumar(
              estado: _estado,
              vista: v,
              ocupado: _ocupado,
              cambioTuDia: cambio ? _tuDia!.nombre : null,
              alSumar: () => _sumar(),
              alCambiar: cambio ? () => _sumar() : () => _sumar(cambiar: true),
              alQuitar: _quitar,
            ),
          ),
          if (v.canciones.isNotEmpty) ...[
            _Encabezado(
              titulo: 'Lo más sonado en ${v.paisNombre.isEmpty ? 'tu país' : v.paisNombre}',
              detalle: 'Últimos 7 días · ${textoOyentes(v.oyentes)}',
              accion: TextButton.icon(
                onPressed: () => _sonar(v.canciones, 0, 'Lo más sonado en ${v.paisNombre}'),
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('Reproducir'),
              ),
            ),
            for (final (i, c) in v.canciones.take(10).indexed)
              FilaRanking(puesto: i + 1, cancion: c, alSonar: () => _sonar(v.canciones, i, 'Lo más sonado en ${v.paisNombre}')),
          ],
          if (v.ciudades.isNotEmpty) ...[
            const _Encabezado(titulo: 'Ciudades', detalle: 'Toca una para ver su top de la semana'),
            for (final (i, c) in v.ciudades.indexed)
              _FilaCiudad(puesto: i + 1, ciudad: c, maximo: v.ciudades.first.oyentes, alTocar: () => _abrirCiudad(c.id, c.nombre)),
          ],
          if (v.vacio)
            const Padding(
              padding: EdgeInsets.fromLTRB(Esp.lado, Esp.xl, Esp.lado, 0),
              child: Text(
                  'Todavía no hay ciudades en el mapa de este país. Cuando 5 personas de una ciudad sumen sus escuchas, '
                  'aparecerá aquí con lo que más suena.',
                  style: estiloSecundario,
                  textAlign: TextAlign.center),
            ),
          const Padding(
            padding: EdgeInsets.fromLTRB(Esp.lado, Esp.xl, Esp.lado, 0),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.shield_moon_outlined, size: 16, color: C.texto3),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                    'Solo se muestran ciudades donde suman 5 personas o más, y una canción entra al top cuando la '
                    'escuchan al menos 3. Nadie puede ver lo que escuchaste tú.',
                    style: estiloDetalle),
              ),
            ]),
          ),
        ],
      ),
    );
  }
}

// ============================================================ el mapa de noche

class _MapaNoche extends StatefulWidget {
  const _MapaNoche({required this.vista, required this.animar, required this.alTocar});
  final VistaPais vista;
  final bool animar;
  final void Function(CiudadMapa c) alTocar;

  @override
  State<_MapaNoche> createState() => _MapaNocheState();
}

class _MapaNocheState extends State<_MapaNoche> with SingleTickerProviderStateMixin {
  Ticker? _ticker;
  final _tiempo = ValueNotifier<Duration>(Duration.zero);
  List<Offset> _puntos = const [];
  Size _tam = Size.zero;

  bool get _quiereAnimar =>
      widget.animar && widget.vista.ciudades.isNotEmpty && !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ajustarTicker();
  }

  @override
  void didUpdateWidget(covariant _MapaNoche old) {
    super.didUpdateWidget(old);
    _ajustarTicker();
  }

  void _ajustarTicker() {
    if (_quiereAnimar) {
      _ticker ??= createTicker((t) => _tiempo.value = t);
      if (!_ticker!.isActive) _ticker!.start();
    } else if (_ticker?.isActive ?? false) {
      _ticker!.stop();
    }
  }

  @override
  void dispose() {
    _ticker?.dispose();
    _tiempo.dispose();
    super.dispose();
  }

  void _tocar(Offset p) {
    final cs = widget.vista.ciudades;
    if (cs.isEmpty || _puntos.length != cs.length) return;
    final maximo = cs.map((c) => c.oyentes).reduce(math.max);
    var mejor = -1;
    var dist = double.infinity;
    for (var i = 0; i < cs.length; i++) {
      final d = (_puntos[i] - p).distance;
      if (d <= radioBurbuja(cs[i].oyentes, maximo) + 16 && d < dist) {
        dist = d;
        mejor = i;
      }
    }
    if (mejor >= 0) widget.alTocar(cs[mejor]);
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.vista;
    final cs = v.ciudades;
    return LayoutBuilder(builder: (context, caja) {
      final ancho = caja.maxWidth;
      final alto = (ancho * 0.92).clamp(240.0, 420.0);
      final tam = Size(ancho, alto);
      if (tam != _tam || _puntos.length != cs.length) {
        _tam = tam;
        _puntos = proyectarCiudades([for (final c in cs) (lat: c.latitud, lon: c.longitud)], tam, margen: 52);
      }
      return Semantics(
        label: cs.isEmpty
            ? 'Mapa de ${v.paisNombre.isEmpty ? 'tu país' : v.paisNombre}: todavía sin ciudades'
            : 'Mapa de ${v.paisNombre} con ${cs.length} ${cs.length == 1 ? 'ciudad' : 'ciudades'}. La lista de abajo tiene lo mismo.',
        child: ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: GestureDetector(
            onTapUp: (d) => _tocar(d.localPosition),
            child: SizedBox(
              width: ancho,
              height: alto,
              child: Stack(children: [
                Positioned.fill(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: PintorMapaNoche(ciudades: cs, puntos: _puntos, tiempo: _tiempo, acento: C.acento),
                    ),
                  ),
                ),
                // el país, como el rótulo de una carta
                Positioned(
                  left: 18,
                  top: 16,
                  right: 18,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(
                      (v.paisNombre.isEmpty ? 'Tu país' : v.paisNombre).toUpperCase(),
                      style: const TextStyle(
                          fontFamily: 'BebasNeue', fontSize: 30, letterSpacing: 3, height: 1, color: C.texto),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      cs.isEmpty ? 'Esta semana, todavía en silencio' : 'Esta semana · ${textoOyentes(v.oyentes)}',
                      style: const TextStyle(fontSize: 12, color: C.texto2, letterSpacing: 0.3),
                    ),
                  ]),
                ),
                if (cs.isEmpty)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(40, 60, 40, 0),
                      child: Text('Aquí se encenderán las ciudades cuando 5 personas de cada una sumen sus escuchas.',
                          textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: C.texto2, height: 1.35)),
                    ),
                  ),
              ]),
            ),
          ),
        ),
      );
    });
  }
}

/// Las ciudades como luces de noche: un halo, una onda que se abre (late más rápido con más gente) y
/// un punto. Tu ciudad va con el color de Caudal. Los nombres se ponen sin encimarse.
class PintorMapaNoche extends CustomPainter {
  PintorMapaNoche({required this.ciudades, required this.puntos, required this.tiempo, required this.acento})
      : super(repaint: tiempo);
  final List<CiudadMapa> ciudades;
  final List<Offset> puntos;
  final ValueNotifier<Duration> tiempo;
  final Color acento;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Offset.zero & size;
    canvas.drawRect(
        r,
        Paint()
          ..shader = const RadialGradient(
            center: Alignment(0, -0.2),
            radius: 1.1,
            colors: [Color(0xFF15203A), _cielo],
          ).createShader(r));
    // retícula de puntos, como una carta náutica
    final reticula = Paint()..color = const Color(0x1AFFFFFF);
    const paso = 22.0;
    for (var y = paso; y < size.height; y += paso) {
      for (var x = paso; x < size.width; x += paso) {
        canvas.drawCircle(Offset(x, y), 0.8, reticula);
      }
    }
    if (ciudades.isEmpty || puntos.length != ciudades.length) return;

    final maximo = ciudades.map((c) => c.oyentes).reduce(math.max);
    final ms = tiempo.value.inMilliseconds;
    // las chicas primero: las grandes (y la mía) quedan encima
    final orden = [for (var i = 0; i < ciudades.length; i++) i]
      ..sort((a, b) {
        if (ciudades[a].mia != ciudades[b].mia) return ciudades[a].mia ? 1 : -1;
        return ciudades[a].oyentes.compareTo(ciudades[b].oyentes);
      });
    for (final i in orden) {
      final c = ciudades[i];
      final p = puntos[i];
      final color = c.mia ? acento : _luz;
      final rad = radioBurbuja(c.oyentes, maximo);
      final periodo = latidoDe(c.oyentes, maximo).inMilliseconds;
      // cada ciudad con su propio desfase: no laten todas a la vez
      final fase = ((ms + c.id * 397) % periodo) / periodo;
      canvas.drawCircle(
          p,
          rad * 2.4,
          Paint()
            ..shader = RadialGradient(colors: [color.withValues(alpha: 0.34), color.withValues(alpha: 0)])
                .createShader(Rect.fromCircle(center: p, radius: rad * 2.4)));
      if (ms > 0) {
        final onda = rad * (1 + 1.5 * Curves.easeOutCubic.transform(fase));
        canvas.drawCircle(
            p,
            onda,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.4
              ..color = color.withValues(alpha: 0.55 * (1 - fase)));
      }
      canvas.drawCircle(p, rad * 0.45, Paint()..color = color);
      canvas.drawCircle(p, rad * 0.2, Paint()..color = Colors.white.withValues(alpha: 0.85));
    }

    // nombres: la mía siempre, luego de mayor a menor mientras no se encimen
    final ocupados = <Rect>[const Rect.fromLTWH(0, 0, 220, 64)];
    final porNombre = [for (var i = 0; i < ciudades.length; i++) i]
      ..sort((a, b) {
        if (ciudades[a].mia != ciudades[b].mia) return ciudades[a].mia ? -1 : 1;
        return ciudades[b].oyentes.compareTo(ciudades[a].oyentes);
      });
    var puestos = 0;
    for (final i in porNombre) {
      if (puestos >= 6) break;
      final c = ciudades[i];
      final rad = radioBurbuja(c.oyentes, maximo);
      final tp = TextPainter(
        textDirection: TextDirection.ltr,
        maxLines: 2,
        ellipsis: '…',
        text: TextSpan(children: [
          TextSpan(
              text: c.mia ? '${c.nombre} · tú' : c.nombre,
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: c.mia ? acento : C.texto)),
          if (c.cancion != null)
            TextSpan(text: '\n${c.cancion!.titulo}', style: const TextStyle(fontSize: 11, color: C.texto2, height: 1.3)),
        ]),
      )..layout(maxWidth: 130);
      final p = puntos[i];
      var izq = p.dx + rad * 0.6 + 6;
      if (izq + tp.width > size.width - 6) izq = p.dx - rad * 0.6 - 6 - tp.width;
      final caja = Rect.fromLTWH(izq, p.dy - tp.height / 2, tp.width, tp.height);
      if (!c.mia && ocupados.any((o) => o.overlaps(caja.inflate(3)))) continue;
      ocupados.add(caja);
      tp.paint(canvas, caja.topLeft);
      puestos++;
    }
  }

  @override
  bool shouldRepaint(PintorMapaNoche o) => o.ciudades != ciudades || o.puntos != puntos || o.acento != acento;
}

// ============================================================ sumar mis escuchas

class _TarjetaSumar extends StatelessWidget {
  const _TarjetaSumar({required this.estado, required this.vista, required this.ocupado, required this.alSumar,
      required this.alCambiar, required this.alQuitar, this.cambioTuDia});
  final EstadoMapa estado;
  final VistaPais vista;
  final bool ocupado;
  final String? cambioTuDia;
  final VoidCallback alSumar, alCambiar, alQuitar;

  @override
  Widget build(BuildContext context) {
    final ciudad = estado.ciudad;
    final activo = estado.activo && ciudad != null;
    final visible = vista.miCiudad?.visible ?? false;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
      decoration: BoxDecoration(
        color: C.superficie,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: activo ? C.acento.withValues(alpha: 0.45) : C.borde),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(activo ? Icons.location_city_rounded : Icons.add_location_alt_outlined,
              color: activo ? C.acento : C.texto2, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(activo ? 'Tus escuchas suman en ${ciudad.nombre}' : 'Sumar mis escuchas al mapa de mi ciudad',
                  style: estiloTituloFila),
              const SizedBox(height: 4),
              Text(
                activo
                    ? (visible
                        ? 'Tu ciudad ya se ve en el mapa. Nadie sabe qué escuchaste tú.'
                        : 'Aún somos pocos aquí. ${ciudad.nombre} aparecerá en el mapa cuando 5 personas de allí sumen sus escuchas.')
                    : 'Viene apagado. Si lo activas, lo que escuches desde hoy cuenta para el top de tu ciudad, sin tu nombre.',
                style: estiloSecundario,
              ),
            ]),
          ),
        ]),
        if (cambioTuDia != null) ...[
          const SizedBox(height: 10),
          Text('En «Tu día» elegiste $cambioTuDia.', style: estiloDetalle),
        ],
        const SizedBox(height: 8),
        Wrap(spacing: 4, runSpacing: 4, alignment: WrapAlignment.end, children: [
          if (!activo)
            FilledButton.icon(
              onPressed: ocupado ? null : alSumar,
              icon: ocupado
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.add_rounded, size: 20),
              label: const Text('Sumar mis escuchas'),
            )
          else ...[
            TextButton(
              onPressed: ocupado ? null : alCambiar,
              child: Text(cambioTuDia != null ? 'Usar $cambioTuDia' : 'Cambiar ciudad'),
            ),
            TextButton(
              onPressed: ocupado ? null : alQuitar,
              style: TextButton.styleFrom(foregroundColor: C.error),
              child: const Text('Quitar mi ciudad'),
            ),
          ],
        ]),
      ]),
    );
  }
}

enum _Respuesta { si, no, otra }

class _HojaPermiso extends StatelessWidget {
  const _HojaPermiso({required this.ciudad, this.detalle = ''});
  final String ciudad, detalle;

  @override
  Widget build(BuildContext context) {
    Widget punto(IconData i, String t) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(i, size: 18, color: C.acento),
            const SizedBox(width: 10),
            Expanded(child: Text(t, style: const TextStyle(fontSize: 14, color: C.texto, height: 1.35))),
          ]),
        );
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(22, 14, 22, 18),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Center(
          child: Container(width: 38, height: 4, decoration: BoxDecoration(color: C.texto3, borderRadius: BorderRadius.circular(2))),
        ),
        const SizedBox(height: 16),
        Text('¿Sumar tus escuchas al mapa de $ciudad?', style: estiloTituloSeccion),
        if (detalle.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(detalle, style: estiloSecundario),
        ],
        const SizedBox(height: 16),
        punto(Icons.location_city_rounded, 'Solo se guarda tu ciudad, la misma de «Tu día». Nunca tu ubicación exacta.'),
        punto(Icons.groups_rounded, 'Tu ciudad aparece cuando suman 5 personas o más, y nadie ve qué escuchaste tú.'),
        punto(Icons.today_rounded, 'Cuenta lo que escuches desde hoy, no lo de antes.'),
        punto(Icons.undo_rounded, 'Puedes quitarlo cuando quieras: tu ciudad se borra del servidor.'),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: FilledButton(onPressed: () => Navigator.pop(context, _Respuesta.si), child: const Text('Sumar mis escuchas')),
        ),
        const SizedBox(height: 4),
        Row(children: [
          TextButton(onPressed: () => Navigator.pop(context, _Respuesta.otra), child: const Text('Es otra ciudad')),
          const Spacer(),
          TextButton(onPressed: () => Navigator.pop(context, _Respuesta.no), child: const Text('Ahora no')),
        ]),
      ]),
    );
  }
}

// ============================================================ listas

class _Encabezado extends StatelessWidget {
  const _Encabezado({required this.titulo, this.detalle, this.accion});
  final String titulo;
  final String? detalle;
  final Widget? accion;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.entreSecciones, Esp.s, Esp.s),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(titulo, style: estiloTituloSeccion),
              if (detalle != null) ...[const SizedBox(height: 2), Text(detalle!, style: estiloDetalle)],
            ]),
          ),
          ?accion,
        ]),
      );
}

/// Una canción con su puesto en el top (el número sí dice algo: es un ranking).
class FilaRanking extends StatelessWidget {
  const FilaRanking({super.key, required this.puesto, required this.cancion, required this.alSonar});
  final int puesto;
  final CancionJuego cancion;
  final VoidCallback alSonar;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: alSonar,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Esp.lado, vertical: 7),
          child: Row(children: [
            SizedBox(
              width: 30,
              child: Text('$puesto',
                  style: TextStyle(
                      fontFamily: 'BebasNeue',
                      fontSize: 24,
                      height: 1,
                      color: puesto <= 3 ? _luz : C.texto3,
                      fontFeatures: const [FontFeature.tabularFigures()])),
            ),
            Portada(url: cancion.miniatura, lado: 46, radio: 8),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(cancion.titulo, maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloTituloFila),
                if (cancion.artista.isNotEmpty)
                  Text(cancion.artista, maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
              ]),
            ),
            IconButton(
              tooltip: 'Reproducir ${cancion.titulo}',
              onPressed: alSonar,
              icon: const Icon(Icons.play_circle_fill_rounded, size: 30),
              color: C.acento,
            ),
          ]),
        ),
      );
}

class _FilaCiudad extends StatelessWidget {
  const _FilaCiudad({required this.puesto, required this.ciudad, required this.maximo, required this.alTocar});
  final int puesto;
  final CiudadMapa ciudad;
  final int maximo;
  final VoidCallback alTocar;

  @override
  Widget build(BuildContext context) {
    final c = ciudad;
    final f = maximo <= 0 ? 0.0 : (c.oyentes / maximo).clamp(0.08, 1.0);
    final color = c.mia ? C.acento : _luz;
    return InkWell(
      onTap: alTocar,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Esp.lado, vertical: 10),
        child: Row(children: [
          Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              boxShadow: [BoxShadow(color: color.withValues(alpha: 0.6), blurRadius: 10)],
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(child: Text(c.nombre, maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloTituloFila)),
                if (c.mia) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(color: C.acento.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(6)),
                    child: Text('Tu ciudad', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: C.acento)),
                  ),
                ],
              ]),
              const SizedBox(height: 2),
              Text(
                c.cancion == null ? textoOyentes(c.oyentes) : '${c.cancion!.titulo} · ${c.cancion!.artista}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: estiloSecundario,
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                    value: f, minHeight: 3, color: color.withValues(alpha: 0.8), backgroundColor: C.superficie3),
              ),
            ]),
          ),
          const SizedBox(width: 12),
          Text(textoOyentes(c.oyentes).replaceFirst(' oyentes', ''), style: estiloDetalle),
          const Icon(Icons.chevron_right_rounded, color: C.texto3),
        ]),
      ),
    );
  }
}

// ============================================================ el top de una ciudad

class HojaCiudadMapa extends StatefulWidget {
  const HojaCiudadMapa({super.key, required this.cargar, required this.nombre, required this.sonar});
  final Future<DetalleCiudad?> Function() cargar;
  final String nombre;
  final void Function(List<CancionJuego> canciones, int inicio, String titulo) sonar;

  @override
  State<HojaCiudadMapa> createState() => _HojaCiudadMapaState();
}

class _HojaCiudadMapaState extends State<HojaCiudadMapa> {
  DetalleCiudad? _d;
  String? _error;
  bool _artistas = false;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar() async {
    try {
      final d = await widget.cargar();
      if (mounted) setState(() => _d = d);
    } catch (e) {
      if (mounted) setState(() => _error = e is ErrorMapa ? e.mensaje : 'No se pudo abrir esta ciudad.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    final titulo = 'Lo más sonado en ${widget.nombre}';
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.72,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (context, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          Center(
            child: Container(
                margin: const EdgeInsets.only(top: 12),
                width: 38,
                height: 4,
                decoration: BoxDecoration(color: C.texto3, borderRadius: BorderRadius.circular(2))),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(Esp.lado, 16, Esp.lado, 4),
            child: Text(widget.nombre.toUpperCase(),
                style: const TextStyle(fontFamily: 'BebasNeue', fontSize: 34, letterSpacing: 2.5, height: 1, color: C.texto)),
          ),
          if (_error != null)
            Padding(padding: const EdgeInsets.all(Esp.lado), child: Text(_error!, style: estiloSecundario))
          else if (d == null)
            const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
          else if (!d.visible)
            Padding(
              padding: const EdgeInsets.all(Esp.lado),
              child: Text(
                  d.mia
                      ? 'Aún somos pocos aquí. Cuando 5 personas de tu ciudad sumen sus escuchas, verás su top.'
                      : 'Esta ciudad todavía no tiene 5 personas sumando sus escuchas, así que su top no se muestra.',
                  style: estiloSecundario),
            )
          else ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Esp.lado),
              child: Text('Últimos 7 días · ${textoOyentes(d.oyentes)}', style: estiloSecundario),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Esp.lado, 14, Esp.lado, 6),
              child: Row(children: [
                Pildora(texto: 'Canciones', activa: !_artistas, alPulsar: () => setState(() => _artistas = false)),
                Pildora(texto: 'Artistas', activa: _artistas, alPulsar: () => setState(() => _artistas = true)),
                const Spacer(),
                if (d.canciones.isNotEmpty)
                  BotonPlay(lado: 46, alPulsar: () => widget.sonar(d.canciones, 0, titulo)),
              ]),
            ),
            if (!_artistas) ...[
              if (d.canciones.isEmpty)
                const Padding(
                    padding: EdgeInsets.all(Esp.lado),
                    child: Text('Todavía ninguna canción la escucharon 3 personas de aquí.', style: estiloSecundario)),
              for (final (i, c) in d.canciones.indexed)
                FilaRanking(puesto: i + 1, cancion: c, alSonar: () => widget.sonar(d.canciones, i, titulo)),
            ] else ...[
              if (d.artistas.isEmpty)
                const Padding(
                    padding: EdgeInsets.all(Esp.lado),
                    child: Text('Todavía ningún artista lo escucharon 3 personas de aquí.', style: estiloSecundario)),
              for (final (i, a) in d.artistas.indexed) _FilaArtista(puesto: i + 1, artista: a, sonar: widget.sonar, titulo: titulo),
            ],
          ],
        ],
      ),
    );
  }
}

class _FilaArtista extends StatelessWidget {
  const _FilaArtista({required this.puesto, required this.artista, required this.sonar, required this.titulo});
  final int puesto;
  final ArtistaMapa artista;
  final String titulo;
  final void Function(List<CancionJuego> canciones, int inicio, String titulo) sonar;

  @override
  Widget build(BuildContext context) {
    final c = artista.cancion;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: Esp.lado),
      leading: SizedBox(
        width: 74,
        child: Row(children: [
          SizedBox(
            width: 28,
            child: Text('$puesto',
                style: TextStyle(fontFamily: 'BebasNeue', fontSize: 24, height: 1, color: puesto <= 3 ? _luz : C.texto3)),
          ),
          Portada(url: c?.miniatura ?? '', lado: 46, circulo: true, icono: Icons.person_rounded),
        ]),
      ),
      title: Text(artista.nombre, maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloTituloFila),
      subtitle: c == null ? null : Text('Lo que más suena: ${c.titulo}', maxLines: 1, overflow: TextOverflow.ellipsis,
          style: estiloSecundario),
      trailing: c == null
          ? null
          : IconButton(
              tooltip: 'Reproducir ${c.titulo}',
              onPressed: () => sonar([c], 0, titulo),
              icon: const Icon(Icons.play_circle_fill_rounded, size: 30),
              color: C.acento,
            ),
    );
  }
}


/// Por si otra pantalla quiere ir directo (por ejemplo, desde un aviso).
Future<void> abrirMapaMusical(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const MapaMusicalPagina()));


