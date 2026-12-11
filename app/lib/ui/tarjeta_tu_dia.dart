import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../nucleo/coleccion.dart';
import '../nucleo/frescura_gustos.dart';
import '../nucleo/lista_tu_dia.dart';
import '../nucleo/red.dart';
import 'comunes.dart';
import 'servicios.dart';
import 'tema.dart';

/// «Lista según tu día» en Inicio: «Tu tarde lluviosa · 25 canciones», con una portada que pinta el cielo de
/// esa franja y ese clima. Se rehace sola al cambiar de franja (madrugada, mañana, mediodía, tarde, noche) o
/// de clima; mientras suena no se toca. Sin canciones suficientes no ocupa lugar.
class TarjetaTuDia extends StatefulWidget {
  const TarjetaTuDia({super.key, this.refresco});

  /// Lo que avisa cuando Inicio se refresca (tirar hacia abajo, volver a la app).
  final Listenable? refresco;

  @override
  State<TarjetaTuDia> createState() => _TarjetaTuDiaState();
}

class _TarjetaTuDiaState extends State<TarjetaTuDia> {
  DiaArmado? _dia;
  int? _lista;
  bool _guardando = false;
  bool _armando = false;
  Timer? _franja;

  @override
  void initState() {
    super.initState();
    widget.refresco?.addListener(_renovar);
    Red.cambios.addListener(_renovar);
    WidgetsBinding.instance.addPostFrameCallback((_) => _cargar());
  }

  @override
  void didUpdateWidget(TarjetaTuDia viejo) {
    super.didUpdateWidget(viejo);
    if (!identical(viejo.refresco, widget.refresco)) {
      viejo.refresco?.removeListener(_renovar);
      widget.refresco?.addListener(_renovar);
    }
  }

  @override
  void dispose() {
    widget.refresco?.removeListener(_renovar);
    Red.cambios.removeListener(_renovar);
    _franja?.cancel();
    super.dispose();
  }

  void _renovar() => _cargar();

  Future<void> _cargar({bool forzar = false}) async {
    if (!mounted || _armando) return;
    // lo que suena no cambia bajo los pies: se rehace cuando deja de sonar
    if (_dia != null && !forzar && FrescuraGustos.sonando(const [ListaTuDia.idContexto])) return;
    final s = Caudal.leer(context);
    _armando = true;
    try {
      // primero lo guardado (aparece al instante), luego lo de ahora
      _dia ??= await DiaColeccion.guardado(s.coleccion);
      if (mounted && _dia != null) setState(() {});
      final d = await DiaColeccion.armar(s.coleccion,
          region: s.ajustes.texto('region'), sinRed: Red.sinRed, forzar: forzar);
      if (!mounted) return;
      final cambio = d?.llave != _dia?.llave || forzar;
      setState(() {
        _dia = d;
        if (cambio) _lista = null;
      });
    } catch (_) {
      // sin lista: la tarjeta no se enseña y no molesta
    } finally {
      _armando = false;
      _programar();
    }
  }

  /// Rehace la lista justo al empezar la franja siguiente.
  void _programar() {
    _franja?.cancel();
    final ahora = DateTime.now();
    _franja = Timer(siguienteFranja(ahora).difference(ahora) + const Duration(seconds: 5), _cargar);
  }

  Future<void> _guardar() async {
    final s = Caudal.leer(context);
    final d = _dia;
    if (d == null) return;
    if (_lista != null) {
      s.abrirElemento(context, {'tipo': 'mi_lista', 'id': _lista, 'titulo': d.titulo});
      return;
    }
    if (_guardando) return;
    setState(() => _guardando = true);
    try {
      final id = await DiaColeccion.guardarComoLista(s.coleccion, d);
      // la portada de la lista es la misma que la de la tarjeta
      try {
        await s.coleccion.ponerPortadaLista(id, await portadaTuDiaPng(d.franja, d.clima));
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _lista = id;
        _guardando = false;
      });
      s.avisar('Guardada en tus listas');
    } catch (_) {
      if (mounted) setState(() => _guardando = false);
      s.avisar('No se pudo guardar la lista. Inténtalo otra vez.');
    }
  }

  void _reproducir() {
    final d = _dia;
    if (d == null || d.pistas.isEmpty) return;
    Caudal.leer(context).reproductor.reproducirLista(d.pistas,
        contexto: {'tipo': 'mix', 'id': ListaTuDia.idContexto, 'titulo': d.titulo});
  }

  Future<void> _cambiarLugar() async {
    final s = Caudal.leer(context);
    final cambiado = await elegirLugarClima(context, s.coleccion);
    if (cambiado && mounted) _cargar(forzar: true);
  }

  @override
  Widget build(BuildContext context) {
    final d = _dia;
    if (d == null || d.pistas.length < ListaTuDia.minimo) return const SizedBox.shrink();
    final paleta = PaletaCielo.de(d.franja, d.clima);
    final total = d.pistas.length;
    final clima = d.clima;
    final detalle = d.sinRed
        ? 'Sin conexión · con lo que tienes en el teléfono'
        : clima == null
            ? 'Con lo que sueles escuchar a esta hora'
            : '${clima.lugar}${clima.temperatura == null ? '' : ' · ${clima.temperatura!.round()}°'} · ${clima.descripcion}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(Esp.lado, 0, Esp.lado, Esp.entreSecciones),
      child: Semantics(
        container: true,
        label: '${d.titulo}, $total canciones',
        child: Pulsable(
          escala: 0.98,
          child: GestureDetector(
            onTap: _reproducir,
            child: AnimatedContainer(
              duration: Mov.color,
              curve: Mov.curva,
              padding: const EdgeInsets.all(Esp.m),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color.lerp(paleta.arriba, C.fondo, 0.35)!, Color.lerp(paleta.abajo, C.fondo, 0.7)!],
                ),
              ),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: SizedBox.square(dimension: 108, child: PortadaTuDia(franja: d.franja, clima: d.clima)),
                ),
                const SizedBox(width: Esp.m),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('SEGÚN TU DÍA',
                        style: TextStyle(
                            fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 1.4, color: paleta.brillo)),
                    const SizedBox(height: 3),
                    Text(d.titulo,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontFamily: 'Poppins', fontSize: 19, fontWeight: FontWeight.w800, height: 1.12,
                            letterSpacing: -0.3)),
                    const SizedBox(height: 2),
                    Text('$total ${total == 1 ? 'canción' : 'canciones'}',
                        style: const TextStyle(fontSize: 12.5, color: Color(0xD9FFFFFF))),
                    const SizedBox(height: 6),
                    // dónde y qué tiempo hace: tocarlo deja cambiar la ciudad
                    InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: _cambiarLugar,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(clima == null ? Icons.schedule_rounded : iconoCielo(clima), size: 14,
                              color: const Color(0xB3FFFFFF)),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(detalle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11.5, color: Color(0xB3FFFFFF))),
                          ),
                        ]),
                      ),
                    ),
                    const SizedBox(height: Esp.s),
                    Row(children: [
                      IconButton.filled(
                        tooltip: 'Reproducir',
                        onPressed: _reproducir,
                        style: IconButton.styleFrom(backgroundColor: Colors.white, foregroundColor: paleta.tinta),
                        icon: const Icon(Icons.play_arrow_rounded),
                      ),
                      const SizedBox(width: Esp.s),
                      Flexible(
                        child: OutlinedButton.icon(
                          onPressed: _guardando ? null : _guardar,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Color(0x88FFFFFF)),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            visualDensity: VisualDensity.compact,
                          ),
                          icon: _guardando
                              ? const SizedBox(
                                  width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : Icon(_lista != null ? Icons.check_circle_rounded : Icons.playlist_add_rounded, size: 19),
                          label: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(_lista != null ? 'Ver la lista' : 'Guardar como lista', maxLines: 1),
                          ),
                        ),
                      ),
                    ]),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

IconData iconoCielo(Clima c) => switch (c.cielo) {
      Cielo.despejado => c.deDia ? Icons.wb_sunny_rounded : Icons.nightlight_round,
      Cielo.nublado => Icons.cloud_rounded,
      Cielo.niebla => Icons.foggy,
      Cielo.llovizna || Cielo.lluvia => Icons.water_drop_rounded,
      Cielo.tormenta => Icons.thunderstorm_rounded,
      Cielo.nieve => Icons.ac_unit_rounded,
    };

// ============================================================ la portada

/// Los colores del cielo de una franja, apagados si está nublado o llueve.
class PaletaCielo {
  const PaletaCielo(this.arriba, this.abajo, this.brillo, this.tinta);
  final Color arriba;
  final Color abajo;

  /// El color del sol, la luna o el rótulo.
  final Color brillo;

  /// Un color oscuro para iconos sobre blanco.
  final Color tinta;

  static PaletaCielo de(Franja f, Clima? c) {
    var p = switch (f) {
      Franja.madrugada => const PaletaCielo(Color(0xFF1B1446), Color(0xFF4B2A6B), Color(0xFFC9B8FF), Color(0xFF1B1446)),
      Franja.manana => const PaletaCielo(Color(0xFF3F8FD8), Color(0xFFF6B38A), Color(0xFFFFE3A3), Color(0xFF1E4F82)),
      Franja.mediodia => const PaletaCielo(Color(0xFF1C7ED6), Color(0xFF7FD0F2), Color(0xFFFFF1A8), Color(0xFF0D4D8C)),
      Franja.tarde => const PaletaCielo(Color(0xFFD9573B), Color(0xFF6B2A6E), Color(0xFFFFC57A), Color(0xFF6B2A3A)),
      Franja.noche => const PaletaCielo(Color(0xFF0B1A3A), Color(0xFF233A6E), Color(0xFFE8ECFF), Color(0xFF0B1A3A)),
    };
    final gris = switch (c?.cielo) {
      Cielo.nublado || Cielo.niebla => 0.4,
      Cielo.llovizna => 0.45,
      Cielo.lluvia => 0.55,
      Cielo.tormenta => 0.65,
      Cielo.nieve => 0.35,
      _ => 0.0,
    };
    if (gris > 0) {
      const pizarra = Color(0xFF4A5565);
      p = PaletaCielo(Color.lerp(p.arriba, pizarra, gris)!, Color.lerp(p.abajo, pizarra, gris * 0.8)!,
          Color.lerp(p.brillo, Colors.white, 0.4)!, p.tinta);
    }
    return p;
  }
}

/// La portada generada: el cielo de la franja con su clima (sol, luna, nubes, lluvia, nieve).
class PortadaTuDia extends StatelessWidget {
  const PortadaTuDia({super.key, required this.franja, this.clima});
  final Franja franja;
  final Clima? clima;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: CustomPaint(painter: PintorCielo(franja, clima), child: const SizedBox.expand()),
      );
}

/// La portada como PNG cuadrado (para la lista guardada).
Future<Uint8List> portadaTuDiaPng(Franja f, Clima? c, {int lado = 600}) async {
  final grabadora = ui.PictureRecorder();
  final lienzo = Canvas(grabadora);
  final tam = Size.square(lado.toDouble());
  PintorCielo(f, c).paint(lienzo, tam);
  final imagen = await grabadora.endRecording().toImage(lado, lado);
  final datos = await imagen.toByteData(format: ui.ImageByteFormat.png);
  imagen.dispose();
  if (datos == null) throw StateError('sin imagen');
  return datos.buffer.asUint8List();
}

class PintorCielo extends CustomPainter {
  PintorCielo(this.franja, this.clima);
  final Franja franja;
  final Clima? clima;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final p = PaletaCielo.de(franja, clima);
    final rect = Offset.zero & size;
    canvas.drawRect(
        rect,
        Paint()
          ..shader = ui.Gradient.linear(Offset(w * 0.2, 0), Offset(w * 0.8, h), [p.arriba, p.abajo]));
    final azar = Random(franja.index * 31 + (clima?.cielo.index ?? 9));
    final cielo = clima?.cielo;
    final nocturna = franja == Franja.noche || franja == Franja.madrugada || (clima != null && !clima!.deDia);

    // estrellas en las horas oscuras con cielo abierto
    if (nocturna && (cielo == null || cielo == Cielo.despejado)) {
      final estrella = Paint()..color = Colors.white.withValues(alpha: 0.75);
      for (var i = 0; i < 26; i++) {
        canvas.drawCircle(Offset(azar.nextDouble() * w, azar.nextDouble() * h * 0.7), w * (0.004 + azar.nextDouble() * 0.006),
            estrella);
      }
    }

    // el astro: alto al mediodía, bajo en la tarde y la mañana
    final altura = switch (franja) {
      Franja.mediodia => 0.26,
      Franja.manana || Franja.tarde => 0.5,
      _ => 0.32,
    };
    final centro = Offset(w * (franja == Franja.tarde ? 0.68 : 0.36), h * altura);
    final radio = w * (nocturna ? 0.12 : 0.16);
    final tapado = cielo == Cielo.lluvia || cielo == Cielo.tormenta || cielo == Cielo.niebla;
    final astro = p.brillo.withValues(alpha: tapado ? 0.35 : 1);
    canvas.drawCircle(
        centro,
        radio * 2.2,
        Paint()
          ..shader = ui.Gradient.radial(centro, radio * 2.2, [astro.withValues(alpha: astro.a * 0.45), astro.withValues(alpha: 0)]));
    canvas.drawCircle(centro, radio, Paint()..color = astro);
    if (nocturna) {
      // la luna: un mordisco del color del cielo
      canvas.drawCircle(centro + Offset(radio * 0.45, -radio * 0.25), radio * 0.88, Paint()..color = Color.lerp(p.arriba, p.abajo, altura)!);
    }

    // horizonte: colinas suaves que le dan suelo a la portada
    final colina = Path()
      ..moveTo(0, h * 0.82)
      ..quadraticBezierTo(w * 0.3, h * 0.7, w * 0.58, h * 0.8)
      ..quadraticBezierTo(w * 0.82, h * 0.88, w, h * 0.76)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(colina, Paint()..color = Color.lerp(p.abajo, Colors.black, 0.45)!);

    // nubes
    if (cielo != null && cielo != Cielo.despejado) {
      final nube = Paint()..color = Colors.white.withValues(alpha: cielo == Cielo.tormenta ? 0.32 : 0.5);
      for (final (x, y, s) in [(0.22, 0.3, 1.0), (0.7, 0.2, 0.8), (0.55, 0.42, 1.15)]) {
        _nube(canvas, Offset(w * x, h * y), w * 0.12 * s, nube);
      }
    }
    if (cielo == Cielo.niebla) {
      final banda = Paint()..color = Colors.white.withValues(alpha: 0.18);
      for (var i = 0; i < 4; i++) {
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * (0.05 + 0.08 * (i % 2)), h * (0.5 + i * 0.09), w * 0.8, h * 0.035),
            Radius.circular(h * 0.02)), banda);
      }
    }

    // lluvia: trazos inclinados; llovizna, más cortos y finos
    if (cielo == Cielo.lluvia || cielo == Cielo.llovizna || cielo == Cielo.tormenta) {
      final fina = cielo == Cielo.llovizna;
      final gota = Paint()
        ..color = Colors.white.withValues(alpha: fina ? 0.45 : 0.6)
        ..strokeWidth = w * (fina ? 0.006 : 0.009)
        ..strokeCap = StrokeCap.round;
      final n = fina ? 26 : 38;
      for (var i = 0; i < n; i++) {
        final x = azar.nextDouble() * w * 1.1;
        final y = h * 0.35 + azar.nextDouble() * h * 0.6;
        final largo = h * (fina ? 0.04 : 0.08);
        canvas.drawLine(Offset(x, y), Offset(x - largo * 0.35, y + largo), gota);
      }
    }
    if (cielo == Cielo.tormenta) {
      final rayo = Path()
        ..moveTo(w * 0.6, h * 0.45)
        ..lineTo(w * 0.52, h * 0.62)
        ..lineTo(w * 0.6, h * 0.62)
        ..lineTo(w * 0.5, h * 0.82)
        ..lineTo(w * 0.66, h * 0.58)
        ..lineTo(w * 0.58, h * 0.58)
        ..lineTo(w * 0.66, h * 0.45)
        ..close();
      canvas.drawPath(rayo, Paint()..color = const Color(0xFFFFE27A));
    }
    if (cielo == Cielo.nieve) {
      final copo = Paint()..color = Colors.white.withValues(alpha: 0.9);
      for (var i = 0; i < 34; i++) {
        canvas.drawCircle(Offset(azar.nextDouble() * w, h * 0.3 + azar.nextDouble() * h * 0.65),
            w * (0.008 + azar.nextDouble() * 0.01), copo);
      }
    }
  }

  void _nube(Canvas canvas, Offset c, double r, Paint pintura) {
    canvas.drawCircle(c, r, pintura);
    canvas.drawCircle(c + Offset(r * 0.95, r * 0.25), r * 0.75, pintura);
    canvas.drawCircle(c + Offset(-r * 0.95, r * 0.3), r * 0.65, pintura);
    canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTRB(c.dx - r * 1.5, c.dy, c.dx + r * 1.6, c.dy + r * 0.95), Radius.circular(r * 0.5)),
        pintura);
  }

  @override
  bool shouldRepaint(PintorCielo o) => o.franja != franja || o.clima?.clave != clima?.clave || o.clima?.deDia != clima?.deDia;
}

// ============================================================ elegir ciudad

/// «¿Dónde estás?»: escribe tu ciudad (nunca se pide el GPS) o quita el clima. Devuelve si cambió algo.
Future<bool> elegirLugarClima(BuildContext context, Coleccion c) async {
  final r = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: C.superficie,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
    builder: (_) => _HojaLugar(coleccion: c),
  );
  return r == true;
}

class _HojaLugar extends StatefulWidget {
  const _HojaLugar({required this.coleccion});
  final Coleccion coleccion;

  @override
  State<_HojaLugar> createState() => _HojaLugarState();
}

class _HojaLugarState extends State<_HojaLugar> {
  final _campo = TextEditingController();
  List<LugarClima> _res = const [];
  bool _buscando = false;
  bool _buscado = false;
  Timer? _espera;

  @override
  void dispose() {
    _espera?.cancel();
    _campo.dispose();
    super.dispose();
  }

  void _escribir(String t) {
    _espera?.cancel();
    _espera = Timer(const Duration(milliseconds: 450), () => _buscar(t));
  }

  Future<void> _buscar(String t) async {
    if (t.trim().length < 2) return;
    setState(() => _buscando = true);
    final r = await ClimaRed.buscar(t);
    if (!mounted) return;
    setState(() {
      _res = r;
      _buscando = false;
      _buscado = true;
    });
  }

  Future<void> _elegir(LugarClima? l, {bool apagar = false}) async {
    await DiaColeccion.ponerLugar(widget.coleccion, l, apagar: apagar);
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 14, 20, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Center(
          child: Container(width: 38, height: 4, decoration: BoxDecoration(color: C.texto3, borderRadius: BorderRadius.circular(2))),
        ),
        const SizedBox(height: 14),
        const Text('¿Dónde estás?', style: estiloTituloSeccion),
        const SizedBox(height: 4),
        const Text('Tu ciudad sirve para saber qué tiempo hace y armar la lista con eso. No se usa tu ubicación exacta.',
            style: estiloSecundario),
        const SizedBox(height: 12),
        TextField(
          controller: _campo,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onChanged: _escribir,
          onSubmitted: _buscar,
          decoration: InputDecoration(
            hintText: 'Escribe tu ciudad',
            prefixIcon: const Icon(Icons.location_city_rounded),
            suffixIcon: _buscando
                ? const Padding(
                    padding: EdgeInsets.all(14), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
                : null,
          ),
        ),
        const SizedBox(height: 8),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 280),
          child: ListView(shrinkWrap: true, children: [
            if (_buscado && _res.isEmpty && !_buscando)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 10),
                child: Text('No encontramos esa ciudad. Revisa cómo se escribe o prueba con una más grande cerca de ti.',
                    style: estiloSecundario),
              ),
            for (final l in _res)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.place_rounded),
                title: Text(l.nombre),
                subtitle: l.detalle.isEmpty ? null : Text(l.detalle, style: estiloSecundario),
                onTap: () => _elegir(LugarClima(l.nombre, l.latitud, l.longitud, detalle: l.detalle)),
              ),
          ]),
        ),
        const SizedBox(height: 4),
        Wrap(spacing: 8, children: [
          TextButton.icon(
            onPressed: () => _elegir(null),
            icon: const Icon(Icons.public_rounded, size: 18),
            label: const Text('Usar la capital de mi país'),
          ),
          TextButton.icon(
            onPressed: () => _elegir(null, apagar: true),
            icon: const Icon(Icons.cloud_off_rounded, size: 18),
            label: const Text('Sin clima'),
          ),
        ]),
      ]),
    );
  }
}
