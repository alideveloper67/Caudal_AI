// «Tu ADN musical»: una tarjeta con cómo es tu música (géneros, energía, horas, artistas y época), lista para
// guardarla o compartirla como imagen. Se abre desde tu perfil y desde Tu biblioteca. La cuenta está en
// nucleo/adn_musical.dart (la misma que en Caudal Escritorio).

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:gal/gal.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../nucleo/adn_musical.dart';
import '../../nucleo/mixes.dart' show Escucha;
import '../servicios.dart';
import '../tema.dart';

/// El color de cada género en la tarjeta.
const coloresGenero = <String, Color>{
  'urbano': Color(0xFFA855F7), 'pop': Color(0xFFEC4899), 'rock': Color(0xFFEF4444), 'hiphop': Color(0xFFF97316),
  'cumbia': Color(0xFFFACC15), 'salsa': Color(0xFFFB7185), 'bachata': Color(0xFFF472B6), 'balada': Color(0xFF60A5FA),
  'regional': Color(0xFF84CC16), 'electronica': Color(0xFF22D3EE), 'folclore': Color(0xFFA3E635),
  'clasica': Color(0xFFC4B5FD), 'kpop': Color(0xFFF0ABFC), 'vallenato': Color(0xFFFCD34D),
};
const _colorOtro = Color(0xFF94A3B8);

Color colorGenero(String g) => coloresGenero[g] ?? _colorOtro;

/// La tarjeta del ADN. Se diseña a 360x640 (sale a 1080x1920 al compartirla) y se escala para caber.
/// [progreso] (0..1) llena las barras al abrirla; la imagen se toma ya llena.
class TarjetaAdn extends StatelessWidget {
  const TarjetaAdn({super.key, required this.adn, this.clave, this.progreso = 1, this.usuario = ''});

  final AdnMusical adn;
  final GlobalKey? clave;
  final double progreso;
  final String usuario;

  static const _blanco70 = Color(0xB3FFFFFF);

  Widget _etiqueta(String t) => Text(t.toUpperCase(),
      style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, letterSpacing: 1.8, color: _blanco70));

  Color get _principal => adn.generos.isEmpty ? const Color(0xFF7C5CFF) : colorGenero(adn.generos.first.clave);

  Widget _barraGeneros() {
    final g = adn.generos;
    final total = g.fold<int>(0, (a, x) => a + x.porcentaje);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          height: 16,
          child: g.isEmpty
              ? Container(color: Colors.white.withValues(alpha: 0.14))
              : Row(children: [
                  for (final x in g)
                    Expanded(
                      flex: math.max(1, (x.porcentaje * 10 * progreso).round()),
                      child: Container(
                        margin: const EdgeInsets.only(right: 2),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(colors: [colorGenero(x.clave), Color.lerp(colorGenero(x.clave), Colors.white, 0.25)!]),
                        ),
                      ),
                    ),
                  if (total < 100 || progreso < 1)
                    Expanded(
                      flex: math.max(1, ((100 - total * progreso) * 10).round()),
                      child: Container(color: Colors.white.withValues(alpha: 0.10)),
                    ),
                ]),
        ),
      ),
      const SizedBox(height: 9),
      if (g.isEmpty)
        const Text('Aún no sabemos tus géneros: escucha un poco más.',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: _blanco70))
      else
        Wrap(spacing: 12, runSpacing: 5, children: [
          for (final x in g.take(4))
            Row(mainAxisSize: MainAxisSize.min, children: [
              Container(width: 9, height: 9, decoration: BoxDecoration(color: colorGenero(x.clave), shape: BoxShape.circle)),
              const SizedBox(width: 5),
              Text('${x.nombre} ${x.porcentaje}%',
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Colors.white)),
            ]),
        ]),
    ]);
  }

  Widget _energia() {
    final e = adn.energia / 100 * progreso;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: _etiqueta('Energía')),
        Text('${(adn.energia * progreso).round()}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: Colors.white)),
      ]),
      const SizedBox(height: 6),
      LayoutBuilder(
        builder: (_, c) => Stack(clipBehavior: Clip.none, children: [
          Container(
            height: 10,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              gradient: const LinearGradient(colors: [Color(0xFF60A5FA), Color(0xFF34D399), Color(0xFFFACC15), Color(0xFFF43F5E)]),
            ),
          ),
          Positioned(
            left: (c.maxWidth - 16) * e,
            top: -3,
            child: Container(
              width: 16,
              height: 16,
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.35), blurRadius: 6)],
              ),
            ),
          ),
        ]),
      ),
      const SizedBox(height: 6),
      Text(adn.energiaNombre, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Colors.white)),
    ]);
  }

  Widget _horas() {
    final h = adn.horas.length == 24 ? adn.horas : List<int>.filled(24, 0);
    final tope = math.max(1, h.fold<int>(0, math.max));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _etiqueta('Cuándo escuchas'),
      const SizedBox(height: 8),
      SizedBox(
        height: 46,
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (var i = 0; i < 24; i++)
            Expanded(
              child: Container(
                height: math.max(3.0, 44.0 * h[i] / tope * progreso),
                margin: const EdgeInsets.symmetric(horizontal: 1.2),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(3),
                  color: franjaDeHora(i) == adn.franja
                      ? Color.lerp(_principal, Colors.white, 0.2)
                      : Colors.white.withValues(alpha: h[i] > 0 ? 0.42 : 0.14),
                ),
              ),
            ),
        ]),
      ),
      const SizedBox(height: 4),
      Row(children: [
        for (final t in const ['0 h', '6 h', '12 h', '18 h', '23 h'])
          Expanded(
            child: Text(t,
                textAlign: t == '0 h' ? TextAlign.left : (t == '23 h' ? TextAlign.right : TextAlign.center),
                style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: Color(0x99FFFFFF))),
          ),
      ]),
      const SizedBox(height: 4),
      Text('Sobre todo ${adn.franjaTexto} · más a las ${adn.horaPico} h',
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Colors.white)),
    ]);
  }

  Widget _baldosa(String titulo, String valor, String detalle, Color color) => Expanded(
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.09),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(titulo.toUpperCase(),
                style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w900, letterSpacing: 1.4, color: color)),
            const SizedBox(height: 3),
            Text(valor,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: Colors.white, height: 1.15)),
            Text(detalle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: _blanco70)),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final a = adn;
    final principal = _principal;
    final segundo = a.generos.length > 1 ? colorGenero(a.generos[1].clave) : const Color(0xFF22D3EE);
    final epoca = a.epoca;
    return MediaQuery.withNoTextScaling(
      child: AspectRatio(
        aspectRatio: 9 / 16,
        child: FittedBox(
          fit: BoxFit.contain,
          child: RepaintBoundary(
            key: clave,
            child: SizedBox(
              width: 360,
              height: 640,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(24),
                child: Stack(children: [
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Color.lerp(const Color(0xFF120B2E), principal, 0.42)!,
                            const Color(0xFF0E0A24),
                            Color.lerp(const Color(0xFF071A2C), segundo, 0.30)!,
                          ],
                        ),
                      ),
                    ),
                  ),
                  // la doble hélice, de fondo
                  Positioned(
                    right: -30,
                    top: 20,
                    bottom: 20,
                    width: 150,
                    child: CustomPaint(painter: PintorHelice(principal, segundo, progreso)),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 24, 24, 18),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Expanded(child: _etiqueta('Mi ADN musical')),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                          decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(20)),
                          child: Text('Últimos ${AdnMusical.dias} días',
                              style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Colors.white)),
                        ),
                      ]),
                      const SizedBox(height: 14),
                      // el cuerpo se encoge un poco si los nombres son muy largos: nunca se sale de la tarjeta
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.topLeft,
                          child: SizedBox(
                            width: 312,
                            child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                      SizedBox(
                        width: 270,
                        child: Text(a.titular,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 29, fontWeight: FontWeight.w900, color: Colors.white, height: 1.08, letterSpacing: -0.8)),
                      ),
                      const SizedBox(height: 6),
                      Text('${a.escuchas} escuchas · ${a.artistasDistintos} artistas',
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: _blanco70)),
                      const SizedBox(height: 18),
                      _etiqueta('Tus géneros'),
                      const SizedBox(height: 8),
                      _barraGeneros(),
                      const SizedBox(height: 18),
                      _energia(),
                      const SizedBox(height: 16),
                      _horas(),
                      const SizedBox(height: 16),
                      _etiqueta('Tus artistas'),
                      const SizedBox(height: 7),
                      Wrap(spacing: 6, runSpacing: 6, children: [
                        for (final (i, x) in a.artistas.take(4).indexed)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: i == 0 ? principal.withValues(alpha: 0.85) : Colors.white.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(x.nombre,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Colors.white)),
                          ),
                      ]),
                                ]),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(children: [
                        _baldosa('Tu época', epoca?.nombre ?? 'De todo un poco',
                            epoca == null ? 'Poca música con año' : '${epoca.porcentaje}% de lo que tiene año',
                            const Color(0xFFFDE68A)),
                        const SizedBox(width: 10),
                        _baldosa('Cómo exploras', a.variedadNombre, '${a.artistasDistintos} artistas distintos',
                            const Color(0xFF99F6E4)),
                      ]),
                      const SizedBox(height: 12),
                      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Image.asset('assets/logo/caudal.png', width: 16, height: 16,
                            errorBuilder: (_, _, _) => const SizedBox(width: 16, height: 16)),
                        const SizedBox(width: 6),
                        Text(usuario.isEmpty ? 'Caudal' : '@$usuario · Caudal',
                            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900, color: Color(0xD9FFFFFF))),
                      ]),
                    ]),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Una doble hélice de ADN con los dos colores principales, que se dibuja según [progreso].
class PintorHelice extends CustomPainter {
  PintorHelice(this.a, this.b, this.progreso);
  final Color a, b;
  final double progreso;

  @override
  void paint(Canvas canvas, Size s) {
    final vueltas = 3.2;
    final pasos = 90;
    final cx = s.width / 2, amp = s.width * 0.36;
    final hasta = (pasos * progreso.clamp(0.0, 1.0)).round();
    final travesano = Paint()
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i <= hasta; i += 3) {
      final t = i / pasos;
      final ang = t * vueltas * 2 * math.pi;
      final y = t * s.height;
      final x1 = cx + amp * math.sin(ang), x2 = cx - amp * math.sin(ang);
      final prof = (math.cos(ang) + 1) / 2;
      travesano.color = Colors.white.withValues(alpha: 0.05 + 0.08 * prof);
      canvas.drawLine(Offset(x1, y), Offset(x2, y), travesano);
    }
    for (final (color, signo) in [(a, 1.0), (b, -1.0)]) {
      for (var i = 0; i <= hasta; i++) {
        final t = i / pasos;
        final ang = t * vueltas * 2 * math.pi;
        final prof = (signo * math.cos(ang) + 1) / 2;
        canvas.drawCircle(Offset(cx + signo * amp * math.sin(ang), t * s.height), 2.2 + 2.2 * prof,
            Paint()..color = color.withValues(alpha: 0.18 + 0.32 * prof));
      }
    }
  }

  @override
  bool shouldRepaint(PintorHelice old) => old.progreso != progreso || old.a != a || old.b != b;
}

/// «Tu ADN musical»: la tarjeta, con «Guardar» y «Compartir».
class AdnMusicalPagina extends StatefulWidget {
  const AdnMusicalPagina({super.key, this.historial, this.ahora});

  /// Para pruebas: si se da, no se lee la colección.
  final List<Escucha>? historial;
  final DateTime? ahora;

  static Future<void> abrir(BuildContext context) => Navigator.of(context, rootNavigator: true)
      .push(MaterialPageRoute<void>(builder: (_) => const AdnMusicalPagina()));

  @override
  State<AdnMusicalPagina> createState() => _AdnMusicalPaginaState();
}

class _AdnMusicalPaginaState extends State<AdnMusicalPagina> {
  final _clave = GlobalKey();
  AdnMusical? _adn;
  String? _error;
  bool _ocupado = false;

  @override
  void initState() {
    super.initState();
    if (widget.historial != null) {
      _adn = AdnMusical.calcular(widget.historial!, ahora: widget.ahora);
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => _cargar());
    }
  }

  Future<void> _cargar() async {
    try {
      final a = await AdnMusical.leer(Caudal.leer(context).coleccion, ahora: widget.ahora);
      if (mounted) setState(() => _adn = a);
    } catch (_) {
      if (mounted) setState(() => _error = 'No se pudo leer lo que escuchaste. Inténtalo otra vez.');
    }
  }

  String get _usuario {
    try {
      return Caudal.leer(context).cuenta.usuario;
    } catch (_) {
      return '';
    }
  }

  void _aviso(String t) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t)));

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
      final nombre = 'caudal_mi_adn_musical_${DateTime.now().millisecondsSinceEpoch}.png';
      XFile adjunto;
      if (kIsWeb) {
        adjunto = XFile.fromData(bytes, mimeType: 'image/png', name: nombre);
      } else {
        final dir = await getTemporaryDirectory();
        final f = File(p.join(dir.path, nombre));
        await f.writeAsBytes(bytes, flush: true);
        adjunto = XFile(f.path, mimeType: 'image/png');
      }
      await SharePlus.instance.share(ShareParams(files: [adjunto], text: 'Mi ADN musical en Caudal'));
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
      await Gal.putImageBytes(await _png(), name: 'caudal_mi_adn_${DateTime.now().millisecondsSinceEpoch}', album: 'Caudal');
      if (mounted) _aviso('Guardada en tu galería (álbum Caudal)');
    } catch (_) {
      if (mounted) _aviso('No se pudo guardar. Revisa el permiso de la galería.');
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = _adn;
    return Scaffold(
      appBar: AppBar(title: const Text('Tu ADN musical')),
      body: a == null
          ? Center(
              child: _error != null
                  ? Padding(padding: const EdgeInsets.all(24), child: Text(_error!, textAlign: TextAlign.center, style: estiloSecundario))
                  : const CircularProgressIndicator.adaptive())
          : !a.suficiente
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.biotech_rounded, size: 56, color: C.texto2),
                      const SizedBox(height: 14),
                      const Text('Tu ADN aún se está formando',
                          textAlign: TextAlign.center, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
                      const SizedBox(height: 8),
                      Text(
                          'Llevas ${a.escuchas} ${a.escuchas == 1 ? 'escucha' : 'escuchas'} en los últimos '
                          '${AdnMusical.dias} días. Con unas ${AdnMusical.escuchasMinimas} ya se ve cómo es tu música.',
                          textAlign: TextAlign.center,
                          style: estiloSecundario),
                    ]),
                  ),
                )
              : Column(children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                      child: Center(
                        child: TweenAnimationBuilder<double>(
                          tween: Tween(begin: 0, end: 1),
                          duration: animacionesActivasAdn(context) ? const Duration(milliseconds: 1100) : Duration.zero,
                          curve: Curves.easeOutCubic,
                          builder: (_, t, _) => Transform.scale(
                            scale: 0.94 + 0.06 * t,
                            child: Opacity(
                              opacity: (0.25 + t).clamp(0.0, 1.0),
                              child: TarjetaAdn(adn: a, clave: _clave, progreso: t, usuario: _usuario),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (a.energiaMedida < 50)
                    const Padding(
                      padding: EdgeInsets.fromLTRB(24, 0, 24, 4),
                      child: Text('La energía se calcula por el género y el ánimo de cada canción cuando aún no se midió su ritmo.',
                          textAlign: TextAlign.center, style: TextStyle(fontSize: 11.5, color: C.texto3)),
                    ),
                  SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                      child: Row(children: [
                        if (!kIsWeb) ...[
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _ocupado ? null : _guardar,
                              icon: const Icon(Icons.download_rounded, size: 18),
                              label: const Text('Guardar'),
                              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46), shape: const StadiumBorder()),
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
                    ),
                  ),
                ]),
    );
  }
}

/// ¿Se animan las cosas? (no, si el teléfono pide menos movimiento).
bool animacionesActivasAdn(BuildContext context) => !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);

/// La entrada al ADN en tu perfil: una franja con la hélice que invita a abrirlo.
class BotonAdnMusical extends StatelessWidget {
  const BotonAdnMusical({super.key, this.color});
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? C.acento;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Esp.lado, 10, Esp.lado, 4),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () => AdnMusicalPagina.abrir(context),
          child: Ink(
            height: 76,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              gradient: LinearGradient(colors: [Color.lerp(const Color(0xFF1A1036), c, 0.55)!, const Color(0xFF0F1A2E)]),
            ),
            child: Row(children: [
              SizedBox(width: 70, height: 76, child: CustomPaint(painter: PintorHelice(c, const Color(0xFF22D3EE), 1))),
              const Expanded(
                child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Tu ADN musical', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: Colors.white)),
                  SizedBox(height: 2),
                  Text('Tus géneros, tu energía y tus horas, en una tarjeta para compartir',
                      maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xCCFFFFFF))),
                ]),
              ),
              const Padding(padding: EdgeInsets.only(right: 12), child: Icon(Icons.chevron_right_rounded, color: Colors.white)),
            ]),
          ),
        ),
      ),
    );
  }
}
