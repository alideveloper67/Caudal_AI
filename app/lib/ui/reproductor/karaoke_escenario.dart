// El escenario del karaoke (donadores), como el del escritorio (escritorio/descargador/ui/karaoke_escenario.py):
// el verso que toca, enorme, palabra por palabra, con la bola que salta de palabra en palabra marcando la voz;
// luces que se mueven con la música; 3-2-1 antes de volver a cantar tras una pausa larga; el siguiente verso
// asomando debajo; los «¡Perfecto!» del puntaje y el medidor del micrófono.
//
// Cómo va fluido en un teléfono sencillo: cada verso se pinta UNA vez en dos imágenes (apagado y encendido,
// más su brillo a un cuarto de tamaño) y en cada cuadro solo se copian los trozos de cada palabra. Las luces
// también están pintadas de antemano. Todo depende de los ms de la canción (no de un reloj propio): en pausa
// no se mueve nada y no se pide ningún cuadro; con «quitar animaciones» no hay entradas, bote ni luces que
// se muevan; con el ahorro de batería se apagan las luces, las motas y el brillo.

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../nucleo/karaoke_audio.dart';
import '../../nucleo/ritmo.dart';
import 'karaoke_piezas.dart';

const entradaMs = 340; // lo que tarda un verso en subir a su sitio
const salidaMs = 300;
const avisoMs = 1100; // «¡Perfecto!»
const cuentaMs = 3000; // 3, 2, 1 antes de entrar
const huecoCuentaMs = 3600; // silencio mínimo para que haya cuenta atrás
const _luces = 5;
const _versosGuardados = 6;

/// Un verso tal como se canta: lo grande, lo de debajo y el tiempo de cada palabra.
@immutable
class VersoEscenario {
  const VersoEscenario({required this.texto, required this.inicio, required this.fin, this.debajo = const [], this.palabras});
  final String texto;
  final int inicio, fin;

  /// Pronunciación o traducción: [(«pron»|«trad», texto)].
  final List<(String, String)> debajo;

  /// Tiempos reales (absolutos) de cada palabra, si la letra los trae y son de [texto].
  final List<(int, int)>? palabras;
}

/// Un «¡Perfecto! +100» que sube y se va; [ms]: el momento de la canción en que salió.
@immutable
class AvisoPuntaje {
  const AvisoPuntaje(this.texto, this.puntos, this.ms);
  final String texto;
  final int puntos, ms;
}

/// Lo que mueve las luces: (energía 0..1, golpe 0..1) en [ms] según el análisis de ritmo (si lo hay).
(double, double) luzDeMusica(AnalisisRitmo? r, int ms, int duracionMs) {
  final s = ms / 1000.0;
  var energia = 0.35 + 0.15 * math.sin(s * 2.1);
  var golpe = 0.0;
  if (r != null) {
    final curva = r.curvaEnergia;
    if (curva.isNotEmpty && duracionMs > 0) {
      final i = (ms / duracionMs * curva.length).floor().clamp(0, curva.length - 1);
      energia = curva[i].clamp(0.0, 1.0);
    } else if (r.energia > 0) {
      energia = (0.25 + 0.6 * r.energia).clamp(0.0, 1.0);
    }
    if (r.bpm > 30 && r.bpm < 260) {
      final pulsos = (s - r.primerTiempo) * r.bpm / 60.0;
      final fase = pulsos - pulsos.floorToDouble();
      golpe = math.pow(1 - fase, 4).toDouble();
    }
  }
  return (energia, golpe);
}

/// Silencio entre versos: cuánto falta para el siguiente y si toca la cuenta atrás. Null si ahora se canta.
({int falta, bool cuenta, bool primero})? esperaKaraoke(List<ItemKaraoke> items, int actual, int ms) {
  if (actual >= 0 && actual < items.length && !items[actual].pausa) return null;
  var j = actual + 1;
  while (j < items.length && items[j].pausa) {
    j++;
  }
  if (j >= items.length) return null;
  // el silencio de antes: desde que acabó el último verso (o desde el principio)
  var finAntes = 0;
  for (var i = j - 1; i >= 0; i--) {
    if (!items[i].pausa) {
      finAntes = items[i].fin;
      break;
    }
  }
  final falta = math.max(0, items[j].inicio - ms);
  final hueco = items[j].inicio - finAntes;
  final primero = !items.take(j).any((x) => !x.pausa);
  return (falta: falta, cuenta: falta <= cuentaMs && hueco >= huecoCuentaMs, primero: primero);
}

double _lim(double x) => x.clamp(0.0, 1.0);
double _outCubic(double t) => 1 - math.pow(1 - _lim(t), 3).toDouble();
double _outBack(double t, [double s = 1.70158]) {
  final x = _lim(t) - 1;
  return x * x * ((s + 1) * x + s) + 1;
}

Color _claro(Color c, double f) => Color.lerp(c, Colors.white, f)!;

/// Un verso ya pintado.
class _Pintado {
  _Pintado(this.w, this.h, this.margen, this.tam, this.palabras, this.apagado, this.encendido, this.halo, this.debajo, this.dpr);
  final double w, h, margen, tam, dpr;
  final List<(Rect, int, int, int)> palabras; // (sitio, desde, hasta, fila)
  final ui.Image apagado, encendido;
  final ui.Image? halo;
  final List<TextPainter> debajo;

  void soltar() {
    apagado.dispose();
    encendido.dispose();
    halo?.dispose();
    for (final t in debajo) {
      t.dispose();
    }
  }
}

class EscenarioKaraoke extends StatefulWidget {
  const EscenarioKaraoke({
    super.key,
    required this.items,
    required this.versoDe,
    required this.ms,
    required this.actual,
    required this.estilo,
    required this.acento,
    required this.acento2,
    this.quieto = false,
    this.ahorro = false,
    this.reservaArriba = 8,
    this.reservaAbajo = 200,
    this.ritmoDe,
    this.duracionMs = 0,
    this.avisos,
    this.firma = '',
  });

  final List<ItemKaraoke> items;

  /// El verso [linea] de la letra (con sus capas y tiempos) para pintarlo.
  final VersoEscenario Function(int linea) versoDe;

  /// Ms de la letra que suenan ahora (ya con el adelanto).
  final ValueListenable<int> ms;

  /// La fila de [items] que suena.
  final ValueListenable<int> actual;

  /// La tipografía de la letra (la elegida en «Diseño»): tamaño y peso los pone el escenario.
  final TextStyle estilo;
  final Color acento, acento2;

  /// Sin entradas, bote ni luces que se muevan («quitar animaciones»).
  final bool quieto;

  /// Ahorro de batería: sin luces, motas ni brillo.
  final bool ahorro;

  /// Lo que tapan la cabecera y los controles (el verso se centra en lo que queda).
  final double reservaArriba, reservaAbajo;
  final AnalisisRitmo? Function()? ritmoDe;
  final int duracionMs;
  final ValueListenable<List<AvisoPuntaje>>? avisos;

  /// Cambia cuando cambian las capas o la letra: los versos pintados se rehacen.
  final String firma;

  @override
  State<EscenarioKaraoke> createState() => EstadoEscenario();
}

@visibleForTesting
class EstadoEscenario extends State<EscenarioKaraoke> {
  final _versos = <String, _Pintado>{};
  final _datos = <int, VersoEscenario>{};
  final _cuentas = <String, TextPainter>{};
  final _luzImg = <int, ui.Image>{};
  double? _abajo;
  int _ultimoMs = 0;
  Size _tamLuces = Size.zero;

  /// Cuántos versos hay pintados ahora (para las pruebas: nunca más de seis).
  @visibleForTesting
  int get versosPintados => _versos.length;

  @override
  void didUpdateWidget(covariant EscenarioKaraoke oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget;
    if (old.firma != widget.firma ||
        old.acento != widget.acento ||
        old.acento2 != widget.acento2 ||
        old.estilo != widget.estilo ||
        old.ahorro != widget.ahorro ||
        !identical(old.items, widget.items)) {
      _olvidar();
    }
    if (old.acento != widget.acento || old.acento2 != widget.acento2) _olvidarLuces();
  }

  void _olvidar() {
    for (final v in _versos.values) {
      v.soltar();
    }
    _versos.clear();
    _datos.clear();
  }

  void _olvidarLuces() {
    for (final i in _luzImg.values) {
      i.dispose();
    }
    _luzImg.clear();
  }

  @override
  void dispose() {
    _olvidar();
    _olvidarLuces();
    for (final t in _cuentas.values) {
      t.dispose();
    }
    super.dispose();
  }

  // ------------------------------------------------------------ medidas

  double tamVerso(Size s) => math.max(26.0, math.min(96.0, math.min(s.width / 9.0, s.height / 6.2)));

  TextStyle _estiloVerso(double tam, {Paint? pintura}) => widget.estilo.copyWith(
        fontSize: tam,
        fontWeight: FontWeight.w900,
        height: 1.13,
        letterSpacing: -0.012 * tam,
        color: pintura == null ? widget.estilo.color : null,
        foreground: pintura,
        shadows: const [],
        decoration: TextDecoration.none,
      );

  // ------------------------------------------------------------ el verso pintado

  _Pintado _verso(int linea, Size s, double dpr) {
    final v = _datos.putIfAbsent(linea, () => widget.versoDe(linea));
    final clave = '$linea|${v.texto}|${s.width.round()}|${s.height.round()}|$dpr';
    final hecho = _versos.remove(clave);
    if (hecho != null) {
      _versos[clave] = hecho; // al final: es el más reciente
      return hecho;
    }
    final p = _pintar(v, s, dpr);
    _versos[clave] = p;
    while (_versos.length > _versosGuardados) {
      _versos.remove(_versos.keys.first)!.soltar();
    }
    return p;
  }

  _Pintado _pintar(VersoEscenario v, Size s, double dpr) {
    final ancho = math.max(140.0, s.width * 0.88);
    var tam = tamVerso(s);
    TextPainter medir(double t, Paint? pintura) => TextPainter(
          text: TextSpan(text: v.texto, style: _estiloVerso(t, pintura: pintura)),
          textAlign: TextAlign.center,
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: ancho);
    var tp = medir(tam, null);
    while (tp.computeLineMetrics().length > 2 && tam > 26) {
      tp.dispose();
      tam *= 0.93;
      tp = medir(tam, null);
    }
    final m = (tam * 0.34).ceilToDouble();
    final w = (tp.width + 2 * m).ceilToDouble();
    final h = (tp.height + 2 * m).ceilToDouble();
    final filas = tp.computeLineMetrics();
    // las franjas de cada fila: la de abajo no tapa los rabos (g, q) de la de arriba
    final franjas = <(double, double)>[];
    for (var j = 0; j < filas.length; j++) {
      final f = filas[j];
      final arriba = j == 0 ? 0.0 : m + f.baseline - f.ascent - f.height * 0.05;
      final abajo = j + 1 == filas.length ? h : m + filas[j + 1].baseline - filas[j + 1].ascent - f.height * 0.05;
      franjas.add((arriba, abajo));
    }
    final aire = tam * 0.14;
    final palabras = <(Rect, int, int, int)>[];
    final tiempos = tiemposDePalabras(v.texto, v.inicio, v.fin, reales: v.palabras);
    var n = 0;
    for (final x in RegExp(r'\S+').allMatches(v.texto)) {
      final cajas = tp.getBoxesForSelection(TextSelection(baseOffset: x.start, extentOffset: x.end));
      if (cajas.isEmpty) continue;
      var r = cajas.first.toRect();
      for (final c in cajas.skip(1)) {
        r = r.expandToInclude(c.toRect());
      }
      final medio = m + r.center.dy;
      var fila = 0;
      for (var j = 0; j < franjas.length; j++) {
        if (medio >= franjas[j].$1 && medio <= franjas[j].$2) fila = j;
      }
      final (t0, t1) = n < tiempos.length ? tiempos[n] : (v.fin, v.fin + 60);
      palabras.add((Rect.fromLTRB(m + r.left - aire, franjas[fila].$1, m + r.right + aire, franjas[fila].$2), t0, t1, fila));
      n++;
    }
    tp.dispose();

    ui.Image lienzo(void Function(Canvas c) pintar, {double escala = 1}) {
      final rec = ui.PictureRecorder();
      final c = Canvas(rec);
      c.scale(dpr * escala);
      pintar(c);
      final pic = rec.endRecording();
      final img = pic.toImageSync(math.max(1, (w * dpr * escala).ceil()), math.max(1, (h * dpr * escala).ceil()));
      pic.dispose();
      return img;
    }

    void texto(Canvas c, Paint p) {
      final t = medir(tam, p);
      t.paint(c, Offset(m, m));
      t.dispose();
    }

    Paint trazo(Color color, double grosor) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = grosor
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..color = color;
    final a = widget.acento, b = widget.acento2;
    final apagado = lienzo((c) {
      texto(c, trazo(const Color(0xD806070E), tam * 0.13));
      texto(c, Paint()..color = const Color(0xECFFFFFF));
    });
    final encendido = lienzo((c) {
      texto(c, trazo(const Color(0xF5FFFFFF), tam * 0.13));
      texto(
          c,
          Paint()
            ..shader = ui.Gradient.linear(Offset(0, m), Offset(0, h - m), [_claro(a, 0.12), _claro(b, 0.10)]));
    });
    // el brillo de detrás, a un cuarto de tamaño (al estirarlo queda difuminado gratis)
    final halo = widget.ahorro
        ? null
        : lienzo((c) {
            for (final (grosor, al) in const [(0.60, 20), (0.42, 30), (0.24, 46)]) {
              texto(c, trazo(a.withAlpha(al), tam * grosor));
            }
          }, escala: 0.25);
    final debajo = <TextPainter>[
      for (final (tipo, t) in v.debajo)
        if (t.trim().isNotEmpty)
          TextPainter(
            text: TextSpan(
              text: t,
              style: TextStyle(
                fontSize: math.max(15.0, tam * 0.3),
                fontWeight: tipo == 'pron' ? FontWeight.w500 : FontWeight.w600,
                fontStyle: tipo == 'pron' ? FontStyle.italic : FontStyle.normal,
                height: 1.25,
                color: tipo == 'pron' ? const Color(0xE6FFE4B2) : const Color(0xD9FFFFFF),
                shadows: const [Shadow(color: Color(0x99000000), blurRadius: 6, offset: Offset(0, 2))],
              ),
            ),
            textAlign: TextAlign.center,
            textDirection: TextDirection.ltr,
            maxLines: 2,
            ellipsis: '…',
          )..layout(maxWidth: s.width * 0.84),
    ];
    return _Pintado(w, h, m, tam, palabras, apagado, encendido, halo, debajo, dpr);
  }

  // ------------------------------------------------------------ luces

  ui.Image? _luz(Color color, double largo, int i) {
    final hecha = _luzImg[i];
    if (hecha != null) return hecha;
    final an = math.max(8.0, largo * 0.30), al = math.max(8.0, largo * 0.5); // a media resolución: es luz
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    for (final (parte, alfa) in const [(1.0, 34), (0.66, 40), (0.34, 52)]) {
      final p = Paint()
        ..shader = ui.Gradient.linear(Offset.zero, Offset(0, al), [
          _claro(color, 0.35).withAlpha(math.min(255, (alfa * 2.1).round())),
          color.withAlpha(alfa),
          color.withAlpha(0),
        ], const [0, 0.35, 1]);
      c.drawPath(
          Path()
            ..moveTo(an * 0.47, 0)
            ..lineTo(an * 0.53, 0)
            ..lineTo(an * (0.5 + 0.5 * parte), al)
            ..lineTo(an * (0.5 - 0.5 * parte), al)
            ..close(),
          p);
    }
    final pic = rec.endRecording();
    final img = pic.toImageSync(an.ceil(), al.ceil());
    pic.dispose();
    _luzImg[i] = img;
    return img;
  }

  /// Lo que hay que tener en cuenta en cada cuadro (sin reconstruir nada).
  void prepararLuces(Size s) {
    if (s != _tamLuces) {
      _tamLuces = s;
      _olvidarLuces();
    }
  }

  double margenAbajo(int ms) {
    final meta = widget.reservaAbajo;
    final dt = ((ms - _ultimoMs).abs() / 1000).clamp(0.0, 0.1);
    _ultimoMs = ms;
    final ahora = _abajo;
    if (ahora == null || widget.quieto) return _abajo = meta;
    return _abajo = ahora + (meta - ahora) * (1 - math.exp(-dt * 7));
  }

  TextPainter cuenta(String s, double tam) {
    final clave = '$s|${tam.round()}';
    return _cuentas.putIfAbsent(clave, () {
      if (_cuentas.length > 12) {
        for (final t in _cuentas.values) {
          t.dispose();
        }
        _cuentas.clear();
      }
      return TextPainter(
        text: TextSpan(text: s, style: _estiloVerso(tam).copyWith(color: Colors.white, height: 1)),
        textDirection: TextDirection.ltr,
      )..layout();
    });
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    return ValueListenableBuilder<int>(
      valueListenable: widget.actual,
      builder: (context, actual, _) {
        final it = actual >= 0 && actual < widget.items.length ? widget.items[actual] : null;
        final etiqueta = it == null || it.pausa ? 'Pausa instrumental' : widget.versoDe(it.linea!).texto;
        return Semantics(
          label: 'Escenario del karaoke',
          value: etiqueta,
          liveRegion: true,
          child: ExcludeSemantics(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: PintorEscenario(this, widget, dpr),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Pinta un cuadro del escenario con lo que ya está pintado en [e].
class PintorEscenario extends CustomPainter {
  PintorEscenario(this.e, this.w, this.dpr) : super(repaint: Listenable.merge([w.ms, w.actual, ?w.avisos]));

  final EstadoEscenario e;
  final EscenarioKaraoke w;
  final double dpr;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final ms = w.ms.value;
    final k = w.actual.value;
    final items = w.items;
    final (energia, golpe) = w.quieto || w.ahorro ? (0.5, 0.0) : luzDeMusica(w.ritmoDe?.call(), ms, w.duracionMs);
    e.prepararLuces(size);
    _vineta(canvas, size);
    if (!w.ahorro) _pintarLuces(canvas, size, ms, energia, golpe);
    if (items.isEmpty) return;

    final arriba = w.reservaArriba;
    final abajo = e.margenAbajo(ms);
    final alto = math.max(80.0, size.height - arriba - abajo);
    final horizontal = size.width > size.height;
    final cy = arriba + alto * (horizontal ? 0.40 : 0.36);
    final tam = e.tamVerso(size);
    var fin = cy + tam * 1.3; // dónde acaba lo de ahora
    final it = k >= 0 && k < items.length ? items[k] : null;
    final t = it == null ? 1 << 30 : ms - it.inicio; // ms desde que entró lo que suena

    // el que se va: sube y se apaga
    if (!w.quieto && k > 0 && t < salidaMs && !items[k - 1].pausa) {
      final u = _outCubic(t / salidaMs);
      final v = e._verso(items[k - 1].linea!, size, dpr);
      _poner(canvas, size, v, cy - u * alto * 0.20, _cabe(v, alto, size) * (1 - 0.16 * u), 1 - u, null, golpe, energia);
    }
    if (it != null && !it.pausa) {
      final v = e._verso(it.linea!, size, dpr);
      final s = _cabe(v, alto, size);
      final u = w.quieto ? 1.0 : _lim(t / entradaMs);
      final y = cy + (1 - _outCubic(u)) * alto * 0.30;
      final z = s * (0.62 + 0.38 * _outBack(u, 1.2)) * (1 + 0.012 * golpe);
      _poner(canvas, size, v, y, z, _lim(u * 2.2), ms, golpe, energia);
      fin = y + (v.h / 2 - v.margen * 0.5) * s;
      // lo de debajo (pronunciación, traducción)
      var yd = y + v.h * z / 2 - v.margen * 0.4 * z;
      for (final tp in v.debajo) {
        if (yd + tp.height > arriba + alto) break;
        tp.paint(canvas, Offset((size.width - tp.width) / 2, yd));
        yd += tp.height + 4;
      }
      fin = math.max(fin, yd);
    } else {
      _espera(canvas, size, k, ms, cy, tam);
    }
    // el siguiente, pequeño y tenue debajo (sin encimarse)
    var j = k + 1;
    while (j < items.length && items[j].pausa) {
      j++;
    }
    if (j < items.length && j >= 0) {
      final v = e._verso(items[j].linea!, size, dpr);
      final sitio = math.max(40.0, arriba + alto - fin);
      final s = math.min(0.52, math.min(size.width * 0.80 / v.w, sitio / math.max(1.0, v.h - v.margen)));
      if (s > 0.18) {
        final entra = w.quieto ? 1.0 : _lim(t / 400);
        final y = fin + math.min(sitio * 0.5, v.h * s * 0.5 + alto * 0.05) + (1 - _outCubic(entra)) * 26;
        canvas.drawImageRect(
          v.apagado,
          Rect.fromLTWH(0, 0, v.apagado.width.toDouble(), v.apagado.height.toDouble()),
          Rect.fromCenter(center: Offset(size.width / 2, y), width: v.w * s, height: v.h * s),
          Paint()
            ..color = Color.fromRGBO(255, 255, 255, 0.55 * entra)
            ..filterQuality = FilterQuality.medium,
        );
      }
    }
    _avisos(canvas, size, ms, arriba, alto, tam);
  }

  double _cabe(_Pintado v, double alto, Size size) =>
      math.min(1.0, math.min(alto * 0.62 / math.max(1.0, v.h - v.margen), size.width * 0.98 / v.w));

  void _poner(Canvas canvas, Size size, _Pintado v, double cy, double escala, double opacidad, int? ms, double golpe,
      double energia) {
    if (opacidad <= 0.01) return;
    canvas.save();
    canvas.translate(size.width / 2, cy);
    canvas.scale(escala);
    canvas.translate(-v.w / 2, -v.h / 2);
    final calidad = Paint()..filterQuality = FilterQuality.low;
    final halo = v.halo;
    if (halo != null) {
      final op = (opacidad * (0.50 + 0.40 * energia + 0.30 * golpe)).clamp(0.0, 1.0);
      canvas.drawImageRect(halo, Rect.fromLTWH(0, 0, halo.width.toDouble(), halo.height.toDouble()),
          Rect.fromLTWH(0, 0, v.w, v.h), Paint()
            ..color = Color.fromRGBO(255, 255, 255, op)
            ..filterQuality = FilterQuality.medium);
    }
    final pinta = Paint()
      ..color = Color.fromRGBO(255, 255, 255, opacidad)
      ..filterQuality = calidad.filterQuality;
    void copiar(ui.Image img, Rect r) => canvas.drawImageRect(
        img, Rect.fromLTRB(r.left * v.dpr, r.top * v.dpr, r.right * v.dpr, r.bottom * v.dpr), r, pinta);
    (Rect, Rect?, double)? bola;
    for (var n = 0; n < v.palabras.length; n++) {
      final (r, t0, t1, fila) = v.palabras[n];
      final u = ms == null ? 1.0 : _lim((ms - t0) / math.max(1, t1 - t0));
      if (u <= 0) {
        copiar(v.apagado, r);
        if (bola == null && n == 0 && ms != null) bola = (r, null, _lim(1 + (ms - t0) / 450));
        continue;
      }
      if (ms != null && u < 1) {
        // la palabra que suena: crece un poco y se va llenando
        final z = w.quieto ? 1.0 : 1 + 0.07 * math.sin(math.pi * math.min(1.0, u * 1.15));
        canvas.save();
        canvas.translate(r.center.dx, r.center.dy);
        canvas.scale(z);
        canvas.translate(-r.center.dx, -r.center.dy);
        copiar(v.apagado, r);
        copiar(v.encendido, Rect.fromLTWH(r.left, r.top, r.width * u, r.height));
        canvas.restore();
        bola = (r, n > 0 && v.palabras[n - 1].$4 == fila ? v.palabras[n - 1].$1 : null, u);
      } else {
        copiar(v.encendido, r);
      }
    }
    if (bola != null && opacidad > 0.5) _bola(canvas, v, bola.$1, bola.$2, bola.$3);
    canvas.restore();
  }

  /// La bola que salta de palabra en palabra.
  void _bola(Canvas canvas, _Pintado v, Rect r, Rect? antes, double u) {
    final x1 = r.center.dx;
    final x0 = antes?.center.dx ?? r.left;
    final llega = _lim(u * 2.2); // llega pronto y bota en el sitio
    final x = antes != null ? x0 + (x1 - x0) * llega : x1;
    final alto = v.margen * 0.95;
    final bote = w.quieto
        ? 0.0
        : llega < 1
            ? math.sin(math.pi * llega) * alto
            : (math.sin(math.pi * (u - 0.4545) * 1.9)).abs() * alto * 0.25;
    final radio = v.margen * 0.24;
    final y = r.top + v.margen * 0.46 - bote;
    canvas.drawCircle(Offset(x, y + radio * 0.25), radio * 1.12, Paint()..color = const Color(0x46000000));
    canvas.drawCircle(
        Offset(x, y),
        radio,
        Paint()
          ..shader = ui.Gradient.radial(
              Offset(x - radio * 0.3, y - radio * 0.35), radio * 1.3, [Colors.white, w.acento]));
  }

  /// Silencio: cuánto falta, y 3-2-1 antes de entrar.
  void _espera(Canvas canvas, Size size, int k, int ms, double cy, double tam) {
    final es = esperaKaraoke(w.items, k, ms);
    final centro = Offset(size.width / 2, cy);
    if (es == null) {
      final tp = e.cuenta('♪', tam * 0.8);
      tp.paint(canvas, centro - Offset(tp.width / 2, tp.height / 2));
      return;
    }
    if (es.cuenta) {
      final n = math.max(1, (es.falta / 1000).ceil());
      final u = 1 - (es.falta / 1000 - (n - 1)); // 0 al aparecer el número, 1 al irse
      final d = tam * 1.05;
      canvas.drawCircle(centro, d, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = tam * 0.10
        ..color = const Color(0x2EFFFFFF));
      canvas.drawArc(Rect.fromCircle(center: centro, radius: d), -math.pi / 2, -2 * math.pi * es.falta / cuentaMs, false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = tam * 0.10
            ..strokeCap = StrokeCap.round
            ..color = w.acento);
      final z = w.quieto ? 1.0 : 1 + 0.55 * (1 - _outCubic(u * 2.4));
      final tp = e.cuenta('$n', tam * 1.15);
      canvas.save();
      canvas.translate(centro.dx, centro.dy);
      canvas.scale(z);
      canvas.saveLayer(null, Paint()..color = Color.fromRGBO(255, 255, 255, _lim(1.25 - u * 0.6)));
      tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
      canvas.restore();
      canvas.restore();
      return;
    }
    final seg = (es.falta / 1000).ceil();
    final texto = es.primero ? 'Entras en $seg s' : 'Instrumental · vuelves en $seg s';
    final tp = TextPainter(
      text: TextSpan(
          text: texto,
          style: TextStyle(
              fontSize: math.max(16.0, tam * 0.36), fontWeight: FontWeight.w800, color: const Color(0xE6FFFFFF),
              shadows: const [Shadow(color: Color(0x80000000), blurRadius: 8, offset: Offset(0, 2))])),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: size.width * 0.9);
    tp.paint(canvas, Offset((size.width - tp.width) / 2, cy - tp.height / 2 + tam * 0.25));
    tp.dispose();
    // tres notas que respiran encima
    final s = ms / 1000;
    for (var i = 0; i < 3; i++) {
      final nota = e.cuenta(i == 1 ? '♫' : '♪', tam * 0.62);
      final y = cy - tam * 0.75 + (w.quieto ? 0 : math.sin(s * 2.4 + i * 1.1) * tam * 0.12);
      canvas.saveLayer(null, Paint()..colorFilter = ColorFilter.mode(_claro(i == 1 ? w.acento2 : w.acento, 0.25), BlendMode.srcIn));
      nota.paint(canvas, Offset(size.width / 2 + (i - 1) * tam * 0.95 - nota.width / 2, y - nota.height / 2));
      canvas.restore();
    }
  }

  void _vineta(Canvas canvas, Size size) {
    final r = Offset.zero & size;
    canvas.drawRect(
        r,
        Paint()
          ..shader = ui.Gradient.radial(Offset(size.width / 2, size.height * 0.45),
              math.max(size.width, size.height) * 0.72, const [Color(0x30000000), Color(0x50000000), Color(0xA0000000)], const [0, 0.55, 1]));
  }

  void _pintarLuces(Canvas canvas, Size size, int ms, double energia, double golpe) {
    final s = ms / 1000;
    final largo = size.height * 1.25;
    final movidas = !w.quieto;
    for (var i = 0; i < _luces; i++) {
      final img = e._luz(i.isEven ? w.acento : w.acento2, largo, i.isEven ? 0 : 1);
      if (img == null) continue;
      final x = size.width * (0.08 + 0.84 * i / (_luces - 1));
      final giro = (movidas ? 24 * math.sin(s * (0.42 + 0.07 * i) + i * 1.7) : 0) + (0.5 - i / (_luces - 1)) * 22;
      final op = _lim(0.26 + 0.50 * energia + 0.45 * golpe * (0.6 + 0.4 * math.sin(i * 2.3 + s)));
      canvas.save();
      canvas.translate(x, -size.height * 0.06);
      canvas.rotate(giro * math.pi / 180);
      final an = img.width * 2.0;
      canvas.drawImageRect(img, Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
          Rect.fromLTWH(-an / 2, 0, an, largo), Paint()
            ..color = Color.fromRGBO(255, 255, 255, op)
            ..filterQuality = FilterQuality.low);
      canvas.restore();
    }
    if (!movidas) return;
    // motas de luz que suben
    final p = Paint();
    for (var i = 0; i < 18; i++) {
      final vida = (s * (0.035 + 0.012 * (i % 5)) + i * 0.137) % 1.0;
      final x = (0.5 + 0.5 * math.sin(i * 12.9898 + vida * 1.7)) * size.width;
      final y = size.height * (1.02 - vida * 1.05);
      final r = 1.2 + (i % 4) * 0.9;
      final op = _lim(math.sin(math.pi * vida) * (0.22 + 0.5 * energia));
      p.color = (i % 3 == 0 ? w.acento : Colors.white).withValues(alpha: op);
      canvas.drawCircle(Offset(x, y), r, p);
    }
  }

  void _avisos(Canvas canvas, Size size, int ms, double arriba, double alto, double tam) {
    final lista = w.avisos?.value ?? const <AvisoPuntaje>[];
    for (final a in lista) {
      final t = ms - a.ms;
      if (t < 0 || t > avisoMs) continue;
      final u = t / avisoMs;
      final tp = TextPainter(
        text: TextSpan(
          text: '${a.texto}  +${a.puntos}',
          style: _estiloAviso(tam * 0.5, a.puntos >= 100 ? const Color(0xFFFFD84A) : _claro(w.acento, 0.3)),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: size.width * 0.95);
      final z = w.quieto ? 1.0 : 0.6 + 0.4 * _outBack(t / 250, 2.2);
      canvas.save();
      canvas.translate(size.width / 2, arriba + alto * 0.10 - u * 26);
      canvas.scale(z);
      canvas.saveLayer(null, Paint()..color = Color.fromRGBO(255, 255, 255, _lim((1 - u) * 2.4)));
      tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
      canvas.restore();
      canvas.restore();
      tp.dispose();
    }
  }

  TextStyle _estiloAviso(double tam, Color c) => TextStyle(
        fontSize: math.max(18.0, tam),
        fontWeight: FontWeight.w900,
        color: c,
        shadows: const [Shadow(color: Color(0xD206070E), blurRadius: 0, offset: Offset(0, 2)), Shadow(color: Color(0x99000000), blurRadius: 10)],
      );

  @override
  bool shouldRepaint(covariant PintorEscenario old) => old.e != e || old.dpr != dpr || old.w != w;
}
