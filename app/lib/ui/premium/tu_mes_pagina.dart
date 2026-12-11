// «Tu mes en Caudal» (donadores): el resumen del mes pasado con sus gráficos, el archivo de los meses
// anteriores y la tarjeta para compartir (historia 9:16 o cuadrada). Quien no es donador ve una vista
// previa difuminada con la invitación a donar. La cuenta está en nucleo/resumen_mensual.dart.

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:gal/gal.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../nucleo/coleccion.dart';
import '../../nucleo/fondo_app.dart';
import '../../nucleo/mixes.dart';
import '../../nucleo/premium.dart';
import '../../nucleo/premium_letras.dart';
import '../../nucleo/resumen_anual.dart' show PuestoAnual;
import '../../nucleo/resumen_mensual.dart';
import '../../nucleo/verso_compartido.dart';
import '../comunes.dart';
import '../paginas/donar.dart' show AvisoDonar;
import '../paginas/historias_ui.dart' show CrearHistoriaPagina, historiasApiDe;
import '../paginas/verso_destinos.dart' show PrecargaHistoria;
import '../plataforma.dart';
import '../servicios.dart';
import '../tema.dart';
import 'elegir_cancion.dart' show esCancionEnLinea;
import 'estilo_premium.dart' show ExclusivoPremium;
import 'resumen_semanal_pagina.dart' show tiempoEscuchado;
import 'tu_mes_graficos.dart';

String _mayus(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

String _miles(int n) {
  final s = '$n';
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write('.');
    b.write(s[i]);
  }
  return b.toString();
}

/// Los textos que salen de la app con el mes.
class TuMesTextos {
  TuMesTextos._();

  /// «Mi canción de noviembre · 38 h de música»: el texto de la historia (cabe en el límite de 80).
  static String historia(ResumenMensual r) {
    final t = 'Mi canción de ${r.mes.nombre} · ${horasCortas(r.minutos)} de música';
    return t.length <= 80 ? t : t.substring(0, 80);
  }
}

/// El formato de la tarjeta para compartir.
enum FormatoTarjeta { historia, cuadrada }

// ---------------------------------------------------------------- la tarjeta para compartir

/// La tarjeta del mes. Se diseña a 360 px de ancho (360x640 la historia, 360x360 la cuadrada) y sale
/// a 1080 px al compartirla; en pantalla se escala para caber.
class TarjetaTuMes extends StatelessWidget {
  const TarjetaTuMes({super.key, required this.resumen, this.formato = FormatoTarjeta.historia, this.clave});

  final ResumenMensual resumen;
  final FormatoTarjeta formato;

  /// Para fotografiarla al compartir.
  final GlobalKey? clave;

  bool get _historia => formato == FormatoTarjeta.historia;

  Widget _etiqueta(String t) => Text(t.toUpperCase(),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 1.6, color: Colors.white.withValues(alpha: 0.72)));

  Widget _cancion(int i, PuestoAnual c, Color acento) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(children: [
          SizedBox(
            width: 20,
            child: Text('${i + 1}',
                style: TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w900, color: i == 0 ? acento : Colors.white.withValues(alpha: 0.65))),
          ),
          Expanded(
            child: Text(c.detalle.isEmpty ? c.nombre : '${c.nombre} · ${c.detalle}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: Colors.white)),
          ),
          const SizedBox(width: 8),
          Text('${c.escuchas}×',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Colors.white.withValues(alpha: 0.7))),
        ]),
      );

  Widget _cifra(String valor, String texto) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(valor,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: Colors.white, height: 1.1)),
          Text(texto,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.75))),
        ]),
      );

  Widget _pie() => Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Image.asset('assets/logo/caudal.png', width: 16, height: 16),
        const SizedBox(width: 6),
        Text('Caudal', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900, color: Colors.white.withValues(alpha: 0.85))),
      ]);

  @override
  Widget build(BuildContext context) {
    final r = resumen;
    final col = ColoresMes.de(r.mes.mes);
    final variacion = textoVariacion(r);
    final alto = _historia ? 640.0 : 360.0;
    final cuerpo = _historia ? _cuerpoHistoria(r, col, variacion) : _cuerpoCuadrada(r, col, variacion);
    // la tarjeta es una imagen de tamaño fijo: no crece con el tamaño de letra del teléfono
    return MediaQuery.withNoTextScaling(
      child: AspectRatio(
        aspectRatio: 360 / alto,
        child: FittedBox(
          fit: BoxFit.contain,
          child: RepaintBoundary(
            key: clave,
            child: SizedBox(
              width: 360,
              height: alto,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(24),
                  gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [col.medio, col.hondo]),
                ),
                child: cuerpo,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _cabecera(ResumenMensual r, ColoresMes col, String? variacion, {required double grande}) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: _etiqueta('Mi mes en Caudal')),
          Text('${r.mes.anio}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Colors.white.withValues(alpha: 0.72))),
        ]),
        const SizedBox(height: 4),
        // «Septiembre» a 50 px no cabe en todas: se encoge lo justo
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(_mayus(r.mes.nombre),
              maxLines: 1,
              style: TextStyle(fontSize: grande, fontWeight: FontWeight.w900, color: Colors.white, height: 1, letterSpacing: -1.5)),
        ),
        const SizedBox(height: 8),
        Row(children: [
          Text(tiempoEscuchado(r.minutos),
              maxLines: 1,
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: col.acento)),
          if (variacion != null) ...[
            const SizedBox(width: 8),
            Flexible(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(20)),
                child: Text(variacion,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Colors.white)),
              ),
            ),
          ],
        ]),
      ]);

  Widget _cuerpoHistoria(ResumenMensual r, ColoresMes col, String? variacion) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 26, 24, 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _cabecera(r, col, variacion, grande: 50),
          const SizedBox(height: 14),
          Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            RelojHoras(minutos: r.minutosPorHora, acento: col.acento, lado: 128),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  _cifra('${r.rachaMasLarga}', r.rachaMasLarga == 1 ? 'día de racha' : 'días de racha'),
                ]),
                const SizedBox(height: 10),
                Row(children: [
                  _cifra(r.primerMes ? '${r.cancionesDistintas}' : '${r.cancionesNuevas}',
                      r.primerMes ? 'canciones' : 'canciones nuevas'),
                ]),
                const SizedBox(height: 10),
                Row(children: [_cifra('${r.artistasDistintos}', 'artistas')]),
              ]),
            ),
          ]),
          const SizedBox(height: 14),
          if (r.artistaTop != null) ...[
            _etiqueta('Mi artista del mes'),
            const SizedBox(height: 2),
            Text(r.artistaTop!.nombre,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: Colors.white, height: 1.15)),
            const SizedBox(height: 12),
          ],
          _etiqueta('Lo más escuchado'),
          const SizedBox(height: 6),
          for (var i = 0; i < r.topCanciones.length; i++) _cancion(i, r.topCanciones[i], col.acento),
          const Spacer(),
          Text(r.frase,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, fontStyle: FontStyle.italic, height: 1.3,
                  color: Colors.white.withValues(alpha: 0.92))),
          const SizedBox(height: 12),
          _pie(),
        ]),
      );

  Widget _cuerpoCuadrada(ResumenMensual r, ColoresMes col, String? variacion) => Padding(
        padding: const EdgeInsets.fromLTRB(22, 20, 22, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: _cabecera(r, col, variacion, grande: 38)),
            const SizedBox(width: 8),
            RelojHoras(minutos: r.minutosPorHora, acento: col.acento, lado: 96),
          ]),
          const SizedBox(height: 12),
          _etiqueta('Lo más escuchado'),
          const SizedBox(height: 6),
          for (var i = 0; i < r.topCanciones.length && i < 3; i++) _cancion(i, r.topCanciones[i], col.acento),
          const Spacer(),
          if (r.artistaTop != null)
            Text('Mi artista: ${r.artistaTop!.nombre}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: Colors.white)),
          const SizedBox(height: 8),
          _pie(),
        ]),
      );
}

// ---------------------------------------------------------------- la vista completa del mes

/// Todo el mes en pantalla: cifras, reloj, semana, tops, géneros y comparación.
class VistaTuMes extends StatelessWidget {
  const VistaTuMes({super.key, required this.resumen, this.alEscuchar});
  final ResumenMensual resumen;
  final VoidCallback? alEscuchar;

  Widget _seccion(String titulo, Widget hijo, {String? detalle}) => Padding(
        padding: const EdgeInsets.only(top: Esp.xl),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(titulo, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Colors.white)),
          if (detalle != null) ...[
            const SizedBox(height: 2),
            Text(detalle, style: TextStyle(fontSize: 13, color: Colors.white.withValues(alpha: 0.75))),
          ],
          const SizedBox(height: Esp.m),
          hijo,
        ]),
      );

  Widget _ficha(String valor, String texto, IconData icono, Color acento) => Container(
        padding: const EdgeInsets.all(Esp.m),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(16)),
        child: Row(children: [
          Icon(icono, size: 22, color: acento),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(valor,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: Colors.white, height: 1.15)),
              Text(texto,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: Colors.white.withValues(alpha: 0.75), height: 1.25)),
            ]),
          ),
        ]),
      );

  Widget _puesto(int i, PuestoAnual c, Color acento, {bool redondo = false}) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(children: [
          SizedBox(
            width: 22,
            child: Text('${i + 1}',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: i == 0 ? acento : Colors.white.withValues(alpha: 0.6))),
          ),
          Portada(url: c.miniatura, lado: 44, radio: 8, circulo: redondo, icono: redondo ? Icons.person_rounded : Icons.music_note_rounded),
          const SizedBox(width: Esp.m),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(c.nombre,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: Colors.white)),
              if (c.detalle.isNotEmpty)
                Text(c.detalle,
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: Colors.white.withValues(alpha: 0.7))),
            ]),
          ),
          const SizedBox(width: 8),
          Text('${c.escuchas}×',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white.withValues(alpha: 0.75))),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final r = resumen;
    final col = ColoresMes.de(r.mes.mes);
    final variacion = textoVariacion(r);
    final h = r.horaTop;
    final d = r.diaTop;
    final ancho = MediaQuery.sizeOf(context).width;
    final reloj = (ancho - 2 * Esp.lado - 32).clamp(160.0, 240.0);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [col.medio, col.hondo, col.hondo]),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Esp.l, Esp.xl, Esp.l, Esp.xl),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('TU MES EN CAUDAL · ${r.mes.anio}',
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: 1.6, color: Colors.white.withValues(alpha: 0.75))),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(_mayus(r.mes.nombre),
                style: const TextStyle(fontSize: 52, fontWeight: FontWeight.w900, height: 1, letterSpacing: -1.8, color: Colors.white)),
          ),
          const SizedBox(height: Esp.m),
          Text(r.frase,
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, height: 1.35, color: Colors.white.withValues(alpha: 0.92))),
          const SizedBox(height: Esp.l),
          LayoutBuilder(builder: (_, c) {
            final dos = c.maxWidth >= 300;
            final w = dos ? (c.maxWidth - Esp.s) / 2 : c.maxWidth;
            return Wrap(spacing: Esp.s, runSpacing: Esp.s, children: [
              SizedBox(
                  width: w,
                  child: _ficha(tiempoEscuchado(r.minutos), variacion ?? 'de música', Icons.headphones_rounded, col.acento)),
              SizedBox(
                  width: w,
                  child: _ficha('${r.rachaMasLarga} ${r.rachaMasLarga == 1 ? 'día' : 'días'}', 'tu racha más larga',
                      Icons.local_fire_department_rounded, col.acento)),
              SizedBox(
                  width: w,
                  child: _ficha(
                      r.primerMes ? '${r.cancionesDistintas}' : '${r.cancionesNuevas}',
                      r.primerMes ? 'canciones distintas' : 'canciones nuevas para ti',
                      Icons.auto_awesome_rounded,
                      col.acento)),
              SizedBox(
                  width: w,
                  child: _ficha(r.primerMes ? '${r.artistasDistintos}' : '${r.artistasNuevos}',
                      r.primerMes ? 'artistas' : 'artistas descubiertos', Icons.explore_rounded, col.acento)),
            ]);
          }),
          if (r.artistasDescubiertos.isNotEmpty) ...[
            const SizedBox(height: Esp.s),
            Text('Descubriste a ${r.artistasDescubiertos.join(', ')}.',
                style: TextStyle(fontSize: 13, color: Colors.white.withValues(alpha: 0.8))),
          ],
          _seccion(
            'Tu reloj',
            Center(child: RelojHoras(minutos: r.minutosPorHora, acento: col.acento, lado: reloj)),
            detalle: h == null ? null : 'Escuchas más a las ${ResumenMensual.hora(h)}. Cada barra es una hora del día.',
          ),
          _seccion('Tu semana', BarrasSemana(minutos: r.minutosPorDia, acento: col.acento),
              detalle: d == null ? null : 'El ${ResumenMensual.nombresDia[d]} es tu día de más música.'),
          _seccion(
            'Canciones del mes',
            Column(children: [
              for (var i = 0; i < r.topCanciones.length; i++) _puesto(i, r.topCanciones[i], col.acento),
              if (alEscuchar != null && r.topPistas.isNotEmpty)
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    onPressed: alEscuchar,
                    style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white, side: BorderSide(color: Colors.white.withValues(alpha: 0.5))),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: Text('Escuchar tu top ${r.topPistas.length}'),
                  ),
                ),
            ]),
          ),
          _seccion('Artistas del mes',
              Column(children: [for (var i = 0; i < r.topArtistas.length; i++) _puesto(i, r.topArtistas[i], col.acento, redondo: true)])),
          _seccion('Tus géneros', BarrasGeneros(generos: r.generos, acento: col.acento)),
          _seccion(
            'Contra ${r.mes.anterior.nombre}',
            r.minutosMesAnterior <= 0
                ? Text('En ${r.mes.anterior.nombre} no hubo música guardada, así que no hay con qué comparar.',
                    style: TextStyle(fontSize: 13, color: Colors.white.withValues(alpha: 0.75)))
                : ComparacionMes(resumen: r, acento: col.acento),
            detalle: variacion,
          ),
          const SizedBox(height: Esp.s),
          Text('${_miles(r.escuchas)} ${r.escuchas == 1 ? 'escucha' : 'escuchas'} en ${r.diasConMusica} '
              '${r.diasConMusica == 1 ? 'día' : 'días'}.',
              style: TextStyle(fontSize: 12, color: Colors.white.withValues(alpha: 0.6))),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------- la página

/// «Tu mes en Caudal»: el mes pasado (o el que se elija del archivo) y la tarjeta para compartir.
class TuMesPagina extends StatefulWidget {
  const TuMesPagina({super.key, this.historial, this.ahora, this.premium, this.mes});

  /// Para pruebas: si se da, no se lee la colección.
  final List<Escucha>? historial;
  final DateTime? ahora;
  final bool Function()? premium;

  /// El mes que se abre (por defecto, el pasado).
  final MesCalendario? mes;

  static Future<void> abrir(BuildContext context, {MesCalendario? mes}) =>
      Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(builder: (_) => TuMesPagina(mes: mes)));

  @override
  State<TuMesPagina> createState() => _TuMesPaginaState();
}

class _TuMesPaginaState extends State<TuMesPagina> {
  final _clave = GlobalKey();
  List<Escucha>? _historial;
  List<MesCalendario> _meses = const [];
  MesCalendario? _mes;
  ResumenMensual? _r;
  String? _error;
  bool _ocupado = false;
  FormatoTarjeta _formato = FormatoTarjeta.historia;
  final _cache = <MesCalendario, ResumenMensual>{};

  DateTime get _hoy => widget.ahora ?? DateTime.now();
  bool get _premium => (widget.premium ?? esPremiumLetras)();

  @override
  void initState() {
    super.initState();
    if (widget.historial != null) {
      _poner(widget.historial!);
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => _cargar());
    }
  }

  Future<void> _cargar() async {
    try {
      final col = Caudal.leer(context).coleccion;
      final h = await Historial.leer(col);
      if (!mounted) return;
      setState(() => _poner(h));
      // abrir la página cuenta como haber visto el aviso de este mes
      if (_premium) await ResumenMensual.marcarAviso(col, ahora: _hoy);
    } catch (_) {
      if (mounted) setState(() => _error = 'No se pudo leer tu historial. Inténtalo otra vez.');
    }
  }

  void _poner(List<Escucha> h) {
    _historial = h;
    _meses = ResumenMensual.mesesConResumen(h, ahora: _hoy);
    final pedido = widget.mes ?? MesCalendario.delResumen(_hoy);
    _elegir(_meses.contains(pedido) || _meses.isEmpty ? pedido : _meses.first);
  }

  void _elegir(MesCalendario m) {
    _mes = m;
    _r = _cache[m] ??= ResumenMensual.calcular(_historial ?? const [], m);
  }

  void _aviso(String t) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t)));

  String get _nombreArchivo => 'caudal_mi_mes_${_mes?.clave ?? ''}_${_formato.name}';

  Future<Uint8List> _png() async {
    await WidgetsBinding.instance.endOfFrame;
    final ro = _clave.currentContext?.findRenderObject();
    if (ro is! RenderRepaintBoundary) throw StateError('la tarjeta aún no se pintó');
    final imagen = await ro.toImage(pixelRatio: 3);
    final datos = await imagen.toByteData(format: ui.ImageByteFormat.png);
    imagen.dispose();
    if (datos == null) throw StateError('no se pudo dibujar la imagen');
    return datos.buffer.asUint8List();
  }

  Future<void> _compartir() async {
    if (_ocupado) return;
    setState(() => _ocupado = true);
    try {
      final bytes = await _png();
      final nombre = '$_nombreArchivo.png';
      XFile adjunto;
      if (kIsWeb) {
        adjunto = XFile.fromData(bytes, mimeType: 'image/png', name: nombre);
      } else {
        final dir = await getTemporaryDirectory();
        final f = File(p.join(dir.path, nombre));
        await f.writeAsBytes(bytes, flush: true);
        adjunto = XFile(f.path, mimeType: 'image/png');
      }
      await SharePlus.instance.share(ShareParams(files: [adjunto], text: 'Mi ${_mes?.nombre ?? 'mes'} en Caudal'));
    } catch (_) {
      if (mounted) _aviso('No se pudo compartir. Inténtalo otra vez.');
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Future<void> _guardar() async {
    if (_ocupado) return;
    setState(() => _ocupado = true);
    try {
      await Gal.putImageBytes(await _png(), name: _nombreArchivo, album: 'Caudal');
      if (mounted) _aviso('Guardada en tu galería (álbum Caudal)');
    } catch (_) {
      if (mounted) _aviso('No se pudo guardar. Revisa el permiso de la galería.');
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  /// La canción del mes que se puede poner en una historia (la primera que suene en otros teléfonos).
  Json? get _pistaHistoria {
    for (final p in _r?.topPistas ?? const <Json>[]) {
      if (esCancionEnLinea(p)) return p;
    }
    return null;
  }

  /// Abre el compositor de historias de siempre con la canción del mes y el texto ya puesto.
  Future<void> _publicarHistoria() async {
    final r = _r, pista = _pistaHistoria;
    if (r == null || pista == null) return;
    final api = historiasApiDe(context);
    if (api == null) {
      _aviso('Para subir una historia entra con tu cuenta y conéctate a internet.');
      return;
    }
    final h = await Navigator.of(context, rootNavigator: true).push<Object?>(MaterialPageRoute(
        builder: (_) => PrecargaHistoria(
              texto: TuMesTextos.historia(r),
              crear: (llave) => CrearHistoriaPagina(key: llave, api: api, pista: VersoCompartido.pistaHistoria(pista)),
            )));
    if (h != null && mounted) _aviso('Tu historia ya está arriba: dura 24 horas.');
  }

  void _escuchar() {
    final r = _r;
    if (r == null || r.topPistas.isEmpty) return;
    Caudal.leer(context).reproducirLista(context, r.topPistas,
        aleatorio: false, contexto: {'tipo': 'seleccion', 'id': 'tu_mes_${r.mes.clave}', 'titulo': 'Tu ${r.mes.nombre}'});
  }

  Widget _archivo() {
    if (_meses.length < 2) return const SizedBox.shrink();
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: Esp.lado),
        children: [
          for (final m in _meses)
            Padding(
              padding: const EdgeInsets.only(right: Esp.s),
              child: ChoiceChip(
                label: Text(m.anio == _hoy.year ? _mayus(m.nombre) : '${_mayus(m.nombreCorto)} ${m.anio}'),
                selected: m == _mes,
                onSelected: (_) {
                  Haptico.toque();
                  setState(() => _elegir(m));
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _compartirSeccion(ResumenMensual r) {
    final alto = MediaQuery.sizeOf(context).height;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.xl, Esp.lado, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Comparte tu mes', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        const Text('Una imagen para tus historias o tus chats.', style: estiloSecundario),
        const SizedBox(height: Esp.m),
        SegmentedButton<FormatoTarjeta>(
          segments: const [
            ButtonSegment(value: FormatoTarjeta.historia, label: Text('Historia'), icon: Icon(Icons.crop_portrait_rounded)),
            ButtonSegment(value: FormatoTarjeta.cuadrada, label: Text('Cuadrada'), icon: Icon(Icons.crop_square_rounded)),
          ],
          selected: {_formato},
          showSelectedIcon: false,
          onSelectionChanged: (s) => setState(() => _formato = s.first),
        ),
        const SizedBox(height: Esp.m),
        Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: (alto * 0.62).clamp(260.0, 560.0), maxWidth: 420),
            child: TarjetaTuMes(resumen: r, formato: _formato, clave: _clave),
          ),
        ),
        const SizedBox(height: Esp.m),
        Row(children: [
          if (!kIsWeb) ...[
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _ocupado ? null : _guardar,
                icon: const Icon(Icons.download_rounded, size: 18),
                label: const Text('Guardar'),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
              ),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            flex: 2,
            child: FilledButton.icon(
              onPressed: _ocupado ? null : _compartir,
              icon: const Icon(Icons.ios_share_rounded, size: 18),
              label: const Text('Compartir'),
              style: FilledButton.styleFrom(
                  backgroundColor: C.acento,
                  foregroundColor: C.acentoTexto,
                  minimumSize: const Size.fromHeight(46),
                  shape: const StadiumBorder()),
            ),
          ),
        ]),
        if (_pistaHistoria != null) ...[
          const SizedBox(height: Esp.s),
          SizedBox(
            width: double.infinity,
            child: TextButton.icon(
              onPressed: _publicarHistoria,
              icon: const Icon(Icons.amp_stories_rounded, size: 18),
              label: const Text('Publicar en mi historia'),
            ),
          ),
        ],
      ]),
    );
  }

  Widget _vacio(String titulo, String texto) => Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.calendar_month_rounded, size: 52, color: C.texto2),
            const SizedBox(height: 14),
            Text(titulo, textAlign: TextAlign.center, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
            const SizedBox(height: 8),
            Text(texto, textAlign: TextAlign.center, style: estiloSecundario),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        // el beneficio puede llegar con la página abierta (se canjea un pase)
        listenable: Listenable.merge([Premium.i, FondoApp.i]),
        builder: (context, _) => Scaffold(
          appBar: AppBar(title: const Text('Tu mes en Caudal')),
          body: !_premium ? const VistaPreviaTuMes() : _cuerpo(),
        ),
      );

  Widget _cuerpo() {
    final r = _r;
    if (_error != null) return _vacio('No se pudo abrir tu mes', _error!);
    if (r == null) return const Center(child: CircularProgressIndicator.adaptive());
    if (!r.suficiente) {
      return _meses.isEmpty
          ? _vacio('Tu primer mes está en camino',
              'Cuando termine un mes con al menos ${ResumenMensual.escuchasMinimas} escuchas, aquí verás su resumen.')
          : Column(children: [
              const SizedBox(height: Esp.s),
              _archivo(),
              Expanded(
                child: _vacio('${_mayus(r.mes.nombre)} sonó poco',
                    'Ese mes hubo ${r.escuchas} ${r.escuchas == 1 ? 'escucha' : 'escuchas'}. Elige otro mes de arriba.'),
              ),
            ]);
    }
    return ListView(padding: const EdgeInsets.only(bottom: 32), children: [
      const SizedBox(height: Esp.s),
      _archivo(),
      if (_meses.length >= 2) const SizedBox(height: Esp.m),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: Esp.lado),
        child: VistaTuMes(resumen: r, alEscuchar: widget.historial == null ? _escuchar : null),
      ),
      _compartirSeccion(r),
    ]);
  }
}

/// Lo que ven quienes no son donadores: un mes de ejemplo, difuminado, y la invitación a donar.
class VistaPreviaTuMes extends StatelessWidget {
  const VistaPreviaTuMes({super.key});

  static final ResumenMensual ejemplo = ResumenMensual(
    mes: const MesCalendario(2026, 11),
    escuchas: 412,
    minutos: 1460,
    diasConMusica: 26,
    rachaMasLarga: 12,
    topCanciones: const [
      PuestoAnual(nombre: 'Canción favorita', detalle: 'Artista', escuchas: 31),
      PuestoAnual(nombre: 'La que no paraba', detalle: 'Artista', escuchas: 24),
      PuestoAnual(nombre: 'Un descubrimiento', detalle: 'Artista', escuchas: 18),
    ],
    topArtistas: const [PuestoAnual(nombre: 'Tu artista', escuchas: 88)],
    generos: const [
      GeneroDelMes(clave: 'pop', nombre: 'Pop', escuchas: 160, porcentaje: 39),
      GeneroDelMes(clave: 'urbano', nombre: 'Urbano', escuchas: 110, porcentaje: 27),
      GeneroDelMes(clave: 'rock', nombre: 'Rock', escuchas: 80, porcentaje: 19),
    ],
    minutosPorHora: const [4, 2, 0, 0, 0, 0, 3, 18, 30, 22, 15, 20, 34, 28, 20, 24, 30, 42, 55, 70, 88, 96, 60, 20],
    minutosPorDia: const [180, 160, 210, 190, 260, 300, 160],
    cancionesNuevas: 38,
    artistasNuevos: 9,
    minutosMesAnterior: 1210,
    frase: 'Noviembre tuvo banda sonora propia.',
  );

  @override
  Widget build(BuildContext context) => Stack(children: [
        Positioned.fill(
          child: IgnorePointer(
            child: ExcludeSemantics(
              child: ImageFiltered(
                imageFilter: ui.ImageFilter.blur(sigmaX: 9, sigmaY: 9, tileMode: TileMode.decal),
                child: SingleChildScrollView(
                  physics: const NeverScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(Esp.lado),
                  child: VistaTuMes(resumen: ejemplo),
                ),
              ),
            ),
          ),
        ),
        Positioned.fill(child: ColoredBox(color: C.fondo.withValues(alpha: 0.35))),
        const ExclusivoPremium(
          icono: Icons.calendar_month_rounded,
          titulo: 'Tu mes en Caudal',
          texto: 'Cada día 1, el resumen de tu mes: tus canciones y artistas, tu hora y tu día de más música, '
              'tus géneros, tu racha y cuánto cambiaste respecto al mes anterior. Con una tarjeta para compartir. '
              'Es un regalo para quienes apoyan a Caudal.',
          accion: AvisoDonar(),
        ),
      ]);
}

// ---------------------------------------------------------------- el aviso del día 1 en Inicio

/// El día 1 (y los días siguientes si aún no se vio): «Tu mes en Caudal ya está listo». Una vez por mes,
/// solo para donadores, dentro de la app. Se carga solo; si no toca, no ocupa nada.
class AvisoTuMes extends StatefulWidget {
  const AvisoTuMes({super.key, this.cargar, this.premium, this.ahora});

  /// Para pruebas: de dónde sale el resumen (null = no toca).
  final Future<ResumenMensual?> Function(Coleccion c)? cargar;
  final bool Function()? premium;
  final DateTime? ahora;

  @override
  State<AvisoTuMes> createState() => _AvisoTuMesState();
}

class _AvisoTuMesState extends State<AvisoTuMes> {
  ResumenMensual? _r;
  bool _pedido = false;

  bool get _premium => (widget.premium ?? esPremiumLetras)();
  DateTime get _hoy => widget.ahora ?? DateTime.now();

  Future<ResumenMensual?> _deHoy(Coleccion c) async {
    if (!await ResumenMensual.tocaAviso(c, ahora: _hoy)) return null;
    final mes = MesCalendario.delResumen(_hoy);
    // el mes pasado y el anterior bastan para la tarjeta (lo «nuevo» se cuenta al abrir la página)
    final h = await Historial.leer(c, desde: mes.anterior.inicio);
    final r = ResumenMensual.calcular(h, mes);
    return r.suficiente ? r : null;
  }

  void _cargar() {
    if (_pedido || !_premium) return;
    _pedido = true;
    final col = Caudal.leer(context).coleccion;
    (widget.cargar ?? _deHoy)(col).then((r) {
      if (mounted && r != null) setState(() => _r = r);
    }).catchError((_) {});
  }

  Future<void> _cerrar() async {
    final col = Caudal.leer(context).coleccion;
    setState(() => _r = null);
    await ResumenMensual.marcarAviso(col, ahora: _hoy);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([Premium.i, FondoApp.i]),
        builder: (context, _) {
          if (_premium && !_pedido) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _cargar() : null);
          final r = _premium ? _r : null;
          if (r == null) return const SizedBox.shrink();
          final col = ColoresMes.de(r.mes.mes);
          return Padding(
            padding: const EdgeInsets.fromLTRB(Esp.lado, 0, Esp.lado, Esp.m),
            child: Material(
              color: Colors.transparent,
              child: Ink(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(22),
                  gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [col.medio, col.hondo]),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(22),
                  onTap: () {
                    Haptico.toque();
                    final mes = r.mes;
                    _cerrar();
                    TuMesPagina.abrir(context, mes: mes);
                  },
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(Esp.l, Esp.m, Esp.xs, Esp.m),
                    child: Row(children: [
                      RelojHoras(minutos: r.minutosPorHora, acento: col.acento, lado: 52, conTexto: false),
                      const SizedBox(width: Esp.m),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('Tu ${r.mes.nombre} en Caudal',
                              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: Colors.white),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis),
                          Text('${tiempoEscuchado(r.minutos)} de música. Toca para ver tu mes y compartirlo.',
                              style: TextStyle(fontSize: 13, color: Colors.white.withValues(alpha: 0.85)),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis),
                        ]),
                      ),
                      IconButton(
                        tooltip: 'Cerrar',
                        icon: const Icon(Icons.close_rounded, color: Colors.white),
                        onPressed: _cerrar,
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          );
        },
      );
}
