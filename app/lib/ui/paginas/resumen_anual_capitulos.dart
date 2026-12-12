import 'dart:math';

import 'package:flutter/material.dart';

import '../../nucleo/adn_musical.dart' show nombresGenero;
import '../../nucleo/generos.dart' show generoDe;
import '../../nucleo/resumen_anual.dart';
import '../../nucleo/resumen_comunidad.dart';
import '../comunes.dart';

/// Los capítulos de «Tu año en Caudal», al estilo de los resúmenes anuales de las apps de música:
/// cada capítulo es una pantalla de un solo color entero y vivo, con la cifra protagonista en
/// grande, una frase corta arriba, un detalle abajo y una o dos formas geométricas que entran
/// girando o deslizándose por detrás (siempre en un tono del mismo fondo, para que el texto se
/// lea igual de bien encima).
///
/// Se dibujan sobre un lienzo de 360 de ancho y alto variable: en la pantalla el alto sale de la
/// proporción del teléfono (de [altoMinimoPantalla] para arriba); al exportar, 640 (historia
/// 1080x1920) o 360 (cuadrada 1080x1080, versión compacta con menos filas).
///
/// [TarjetaAnual.t] va de 0 a 1 y mueve la entrada de cada pieza; [TarjetaAnual.fase] va de 0 a 1
/// durante todo el capítulo y da a las formas una deriva lenta. Con «quitar animaciones» los dos
/// llegan ya en 1.

const anchoLienzo = 360.0;
const altoHistoria = 640.0;
const altoCuadrada = 360.0;

/// El alto útil más bajo (sin lo que tapan las barras y los botones) con que se pinta un capítulo en la
/// pantalla; por debajo, el lienzo se encoge entero.
const altoMinimoPantalla = 510.0;

// ---------------------------------------------------------------- colores

const verdeAnual = Color(0xFF1ED760);
const rojoAnual = Color(0xFFFF4632);
const azulAnual = Color(0xFF2D46B9);
const rosaAnual = Color(0xFFF037A5);
const limaAnual = Color(0xFFCDF564);
const amarilloAnual = Color(0xFFFFC864);
const mentaAnual = Color(0xFF9BF0E1);
const celesteAnual = Color(0xFF509BF5);
const paletaAnual = [verdeAnual, rojoAnual, azulAnual, rosaAnual, limaAnual, amarilloAnual, mentaAnual, celesteAnual];

/// El color entero de cada capítulo. Dos capítulos seguidos nunca comparten color (con o sin los
/// capítulos de donador y el de la comunidad).
const colorCapitulo = <String, Color>{
  'portada': verdeAnual,
  'minutos': azulAnual,
  'primera': amarilloAnual,
  'meses': rosaAnual,
  'horas': mentaAnual,
  'canciones': limaAnual,
  'repetida': rojoAnual,
  'artistas': celesteAnual,
  'descubiertos': verdeAnual,
  'estaciones': rojoAnual,
  'animos': mentaAnual,
  'racha': amarilloAnual,
  'tipo': rosaAnual,
  'comunidad': rojoAnual,
  'mezcla': mentaAnual,
  'cierre': azulAnual,
};

/// El color de la tarjeta «Tu resumen» (la del cierre, la que más se comparte).
const colorTarjetaResumen = limaAnual;

const oroAnual = [Color(0xFFF6E7B0), Color(0xFFC9A24A), Color(0xFF8C6A1F), Color(0xFFE9D18A)];

const _negro = Color(0xFF000000);
const _blanco = Color(0xFFFFFFFF);

Color fondoCapitulo(String capitulo) => colorCapitulo[capitulo] ?? verdeAnual;

/// Contraste WCAG entre dos colores (1 a 21).
double contrasteAnual(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (max(la, lb) + 0.05) / (min(la, lb) + 0.05);
}

/// Negro sobre los fondos claros, blanco sobre los oscuros: el que más contraste dé.
Color tintaSobre(Color fondo) => contrasteAnual(fondo, _negro) >= contrasteAnual(fondo, _blanco) ? _negro : _blanco;

/// El tono de las formas de fondo: se aleja del texto, así el texto encima se lee aún mejor.
Color tonoDe(Color fondo) {
  if (tintaSobre(fondo) == _blanco) return Color.lerp(fondo, _negro, 0.28)!;
  return fondo.computeLuminance() > 0.45 ? Color.lerp(fondo, _negro, 0.15)! : Color.lerp(fondo, _blanco, 0.26)!;
}

/// El género que más sonó en tu año, deducido de tus canciones más escuchadas (null si no se sabe).
String? generoDelAnio(ResumenAnual r) {
  final cuenta = <String, int>{};
  for (final (i, p) in r.topPistas.indexed) {
    final g = generoDe(p);
    if (g == null) continue;
    cuenta[g] = (cuenta[g] ?? 0) + (i < r.topPistasVeces.length ? r.topPistasVeces[i] : 1);
  }
  if (cuenta.isEmpty) return null;
  final mejor = cuenta.entries.reduce((a, b) => b.value > a.value ? b : a).key;
  return nombresGenero[mejor] ?? mejor;
}

/// Lo que la tarjeta puede hacer cuando se ve en la pantalla (en las imágenes exportadas no hay botones).
class AccionesAnual {
  const AccionesAnual({this.alMezclar, this.alSumar, this.alNoSumar, this.alDonar});
  final VoidCallback? alMezclar;
  final VoidCallback? alSumar;
  final VoidCallback? alNoSumar;
  final VoidCallback? alDonar;
}

/// Una tarjeta del año: el fondo de color con sus formas, la cabecera, el pie y el contenido del
/// capítulo [capitulo].
class TarjetaAnual extends StatelessWidget {
  const TarjetaAnual({
    super.key,
    required this.capitulo,
    required this.r,
    this.alto = altoHistoria,
    this.t = 1,
    this.fase = 1,
    this.donador = false,
    this.comunidad,
    this.compartir,
    this.interactivo = false,
    this.acciones = const AccionesAnual(),
    this.extrasDonador = 0,
    this.margen = EdgeInsets.zero,
  });

  final String capitulo;
  final ResumenAnual r;
  final double alto;
  final double t;
  final double fase;
  final bool donador;
  final ComunidadAnual? comunidad;

  /// ¿Eligió sumar su año a la comunidad? (null: aún no se le preguntó).
  final bool? compartir;
  final bool interactivo;
  final AccionesAnual acciones;

  /// Cuántos capítulos más vería siendo donador (para la línea discreta del cierre).
  final int extrasDonador;

  /// Lo que tapan las barras y los botones de la página (en la pantalla el color y las formas llegan
  /// hasta los bordes, pero el contenido se queda dentro).
  final EdgeInsets margen;

  double get _util => alto - margen.vertical;
  bool get compacto => _util < 500;
  bool get grande => _util >= 680;

  @override
  Widget build(BuildContext context) {
    // la imagen exportada del cierre ES la tarjeta «Tu resumen»; en la pantalla se ve dentro de su marco
    if (capitulo == 'cierre' && !interactivo) return TarjetaResumen(k: this, alto: alto);
    final fondo = fondoCapitulo(capitulo);
    final tinta = tintaSobre(fondo);
    final relleno = (compacto ? const EdgeInsets.fromLTRB(22, 18, 22, 14) : const EdgeInsets.fromLTRB(26, 22, 26, 18)) + margen;
    return SizedBox(
      width: anchoLienzo,
      height: alto,
      child: ClipRect(
        child: ColoredBox(
          color: fondo,
          child: CustomPaint(
            painter: _Formas(capitulo, fondo, t, fase),
            child: Padding(
              padding: relleno,
              child: DefaultTextStyle.merge(
                style: TextStyle(color: tinta, fontSize: 14, height: 1.2, decoration: TextDecoration.none),
                child: IconTheme.merge(
                  data: IconThemeData(color: tinta),
                  child: capitulo == 'cierre'
                      ? _MarcoCierre(k: this, tinta: tinta)
                      : Column(children: [
                          _Cabecera(anio: r.anio, donador: donador, tinta: tinta),
                          SizedBox(height: compacto ? 10 : 18),
                          Expanded(child: SizedBox(width: double.infinity, child: _Contenido(this, fondo, tinta))),
                          SizedBox(height: compacto ? 8 : 12),
                          _Pie(tinta: tinta),
                        ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Cabecera extends StatelessWidget {
  const _Cabecera({required this.anio, required this.donador, required this.tinta});
  final int anio;
  final bool donador;
  final Color tinta;

  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(
          child: Text('TU AÑO EN CAUDAL · $anio',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 1.6, color: tinta)),
        ),
        if (donador) const _PildoraDonador(),
      ]);
}

/// La marca, discreta, abajo a la izquierda.
class _Pie extends StatelessWidget {
  const _Pie({required this.tinta});
  final Color tinta;

  @override
  Widget build(BuildContext context) => Row(children: [
        Image.asset('assets/logo/caudal.png', width: 16, height: 16, errorBuilder: (_, _, _) => const SizedBox(width: 16)),
        const SizedBox(width: 6),
        Text('Caudal', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, letterSpacing: -0.2, color: tinta)),
      ]);
}

class _PildoraDonador extends StatelessWidget {
  const _PildoraDonador();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), color: const Color(0xFF17130B)),
        child: ShaderMask(
          shaderCallback: (b) => const LinearGradient(colors: oroAnual).createShader(b),
          child: const Text('EDICIÓN DONADOR',
              style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w900, letterSpacing: 1.3, color: _blanco)),
        ),
      );
}

// ---------------------------------------------------------------- formas de fondo

/// Una o dos formas grandes y simples por capítulo, en un tono del fondo. Entran con [t] (crecen,
/// giran o se deslizan) y derivan despacio con [fase].
class _Formas extends CustomPainter {
  _Formas(this.capitulo, this.fondo, this.t, this.fase);
  final String capitulo;
  final Color fondo;
  final double t;
  final double fase;

  @override
  void paint(Canvas canvas, Size s) {
    final tono = tonoDe(fondo);
    final medio = Color.lerp(fondo, tono, 0.55)!;
    final w = s.width, h = s.height;
    double ent(double desde) => Curves.easeOutCubic.transform(((t - desde) / 0.75).clamp(0.0, 1.0));
    final e = ent(0), e2 = ent(0.15);
    final d = fase; // deriva lenta
    Paint lleno(Color c) => Paint()..color = c;
    Paint aro(Color c, double ancho) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = ancho;

    void circulo(Offset c, double radio, [Color? col]) {
      if (radio > 0) canvas.drawCircle(c, radio, lleno(col ?? tono));
    }

    void anillo(Offset c, double radio, double ancho, [Color? col]) {
      if (radio > 0) canvas.drawCircle(c, radio, aro(col ?? tono, ancho));
    }

    void bloque(Offset c, double lado, double angulo, {double radio = 24, Color? col, double? alto}) {
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(angulo);
      canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: lado, height: alto ?? lado), Radius.circular(radio)),
          lleno(col ?? tono));
      canvas.restore();
    }

    void onda(double base, double amplitud, double fasePi, Color col, {double corrimiento = 0}) {
      final p = Path()..moveTo(-w, h);
      for (var x = -w; x <= w * 2; x += 6) {
        p.lineTo(x + corrimiento, base + sin(x / w * 2 * pi * 1.2 + fasePi) * amplitud);
      }
      p
        ..lineTo(w * 2, h)
        ..close();
      canvas.drawPath(p, lleno(col));
    }

    switch (capitulo) {
      case 'portada':
        circulo(Offset(w * 0.96, h * 0.80 - 12 * d), w * 0.66 * e);
        anillo(Offset(w * 0.96, h * 0.80 - 12 * d), w * 0.84 * e2, 3, medio);
      case 'minutos':
        onda(h * 0.70, 16, 2 * pi * d * 0.5, medio, corrimiento: (1 - e) * w);
        onda(h * 0.80, 14, pi + 2 * pi * d * 0.5, tono, corrimiento: -(1 - e2) * w);
      case 'primera':
        circulo(Offset(w * 1.02, h * 0.08 + 10 * d), w * 0.46 * e);
        circulo(Offset(w * 0.06, h * 0.92), 46 * e2, medio);
      case 'meses':
        bloque(Offset(w * 0.86 + (1 - e) * w * 0.6, h * 0.10), 150, 0.35 - (1 - e) * 1.3 + 0.1 * d, radio: 28);
        bloque(Offset(w * 1.0 + (1 - e2) * w * 0.6, h * 0.25), 90, -0.25 + (1 - e2) * 1.1 - 0.1 * d, radio: 18, col: medio);
      case 'horas':
        final c = Offset(w * 0.94, h * 0.10);
        for (final (i, radio) in [52.0, 98.0, 144.0].indexed) {
          anillo(c, radio * ent(i * 0.1), 18, i.isEven ? tono : medio);
        }
        // una aguja que gira despacio
        final a = -pi / 2 + 2 * pi * (0.3 * e + 0.15 * d);
        canvas.drawLine(c, c + Offset(cos(a), sin(a)) * 150 * e, aro(tono, 10)..strokeCap = StrokeCap.round);
      case 'canciones':
        circulo(Offset(-w * 0.12, h * 0.62 + 10 * d), w * 0.58 * e);
      case 'repetida':
        final c = Offset(w * 0.84, h * 0.86);
        circulo(c, 160 * e);
        for (final radio in [128.0, 100.0, 72.0]) {
          anillo(c, radio * e2, 2, medio);
        }
        circulo(c, 26 * e2, fondo);
      case 'artistas':
        bloque(Offset(w * 0.92 + (1 - e) * w * 0.6, h * 0.14), 230, 0.6 - (1 - e) * 1.5 + 0.08 * d, radio: 32);
      case 'descubiertos':
        circulo(Offset(w * 0.86, h * 0.14 + 8 * d), 78 * e);
        circulo(Offset(w * 0.56, h * 0.06), 26 * ent(0.12), medio);
        circulo(Offset(w * 0.98, h * 0.34 - 8 * d), 30 * ent(0.24), medio);
      case 'estaciones':
        circulo(Offset(w, 0), w * 0.48 * e);
        circulo(Offset(0, h), w * 0.36 * e2, medio);
      case 'animos':
        circulo(Offset(w * 0.98, h * 0.04 + 10 * d), w * 0.5 * e);
        anillo(Offset(w * 0.98, h * 0.04 + 10 * d), w * 0.62 * e2, 3, medio);
      case 'racha':
        // una escalera que sube
        for (var i = 0; i < 4; i++) {
          final a = ent(i * 0.1);
          final alto = (h * 0.12 + (i + 1) * h * 0.075) * a;
          canvas.drawRRect(
              RRect.fromRectAndCorners(Rect.fromLTWH(w - (4 - i) * 56.0, h - alto, 56, alto),
                  topLeft: const Radius.circular(10), topRight: const Radius.circular(10)),
              lleno(i.isEven ? tono : medio));
        }
      case 'tipo':
        final c = Offset(w * 0.84, h * 0.80);
        anillo(c, 128 * e2, 3, medio);
        bloque(c, 170 * e, pi / 4 + (1 - e) * 1.6 + 0.2 * d, radio: 22);
      case 'comunidad':
        for (final (i, c) in [Offset(w * 0.80, h * 0.10), Offset(w * 0.96, h * 0.19), Offset(w * 0.72, h * 0.23)].indexed) {
          anillo(c + Offset(0, 6 * d * (i.isEven ? 1 : -1)), 64 * ent(i * 0.12), 14, i == 1 ? medio : tono);
        }
      case 'mezcla':
        final c = Offset(w * 0.92, h * 0.12);
        circulo(c, 120 * e);
        for (final radio in [96.0, 72.0]) {
          anillo(c, radio * e2, 2, medio);
        }
        circulo(c, 20 * e2, fondo);
      case 'resumen': // la tarjeta del cierre
        circulo(Offset(w * 1.0, h * 0.02), w * 0.42 * e);
        circulo(Offset(-w * 0.06, h * 0.99), w * 0.30 * e2, medio);
      default: // el marco del cierre en la pantalla
        circulo(Offset(-w * 0.1, h * 0.88 - 10 * d), w * 0.62 * e);
        bloque(Offset(w * 0.96 + (1 - e2) * w * 0.5, h * 0.08), 160, 0.5 - (1 - e2) * 1.2 + 0.1 * d, radio: 28, col: medio);
    }
  }

  @override
  bool shouldRepaint(_Formas o) => o.capitulo != capitulo || o.fondo != fondo || o.t != t || o.fase != fase;
}

// ---------------------------------------------------------------- piezas

double _avance(double t, int i, {double dura = 0.5}) => Curves.easeOutCubic.transform(((t - i * 0.08) / dura).clamp(0.0, 1.0));

/// Una pieza que entra (sube y aparece) cuando le toca según [t].
class _Entra extends StatelessWidget {
  const _Entra(this.t, this.i, this.child);
  final double t;
  final int i;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final a = _avance(t, i);
    if (a >= 1) return child;
    return Opacity(opacity: a, child: Transform.translate(offset: Offset(0, 16 * (1 - a)), child: child));
  }
}

/// La cifra protagonista: entra creciendo desde abajo.
class _EntraCifra extends StatelessWidget {
  const _EntraCifra(this.t, this.i, this.child);
  final double t;
  final int i;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final a = _avance(t, i, dura: 0.6);
    if (a >= 1) return child;
    return Opacity(
      opacity: a,
      child: Transform.translate(
        offset: Offset(0, 28 * (1 - a)),
        child: Transform.scale(scale: 0.82 + 0.18 * a, alignment: Alignment.bottomLeft, child: child),
      ),
    );
  }
}

/// Una fila de ranking: entra deslizándose desde la derecha, una detrás de otra.
class _EntraLado extends StatelessWidget {
  const _EntraLado(this.t, this.i, this.child);
  final double t;
  final int i;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final a = _avance(t, i, dura: 0.45);
    if (a >= 1) return child;
    return Opacity(opacity: a, child: Transform.translate(offset: Offset(48 * (1 - a), 0), child: child));
  }
}

String _plural(int n, String uno, String varios) => n == 1 ? uno : varios;

String _mayuscula(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

/// Una carátula cuadrada con esquinas de 8; sin imagen, un cuadro del tono del fondo con su icono.
class _Caratula extends StatelessWidget {
  const _Caratula({required this.url, required this.lado, required this.fondo, this.icono = Icons.music_note_rounded});
  final String url;
  final double lado;
  final Color fondo;
  final IconData icono;

  @override
  Widget build(BuildContext context) {
    if (url.isNotEmpty) return Portada(url: url, lado: lado, radio: 8, icono: icono);
    final tinta = tintaSobre(fondo);
    return Container(
      width: lado,
      height: lado,
      decoration: BoxDecoration(color: tonoDe(fondo), borderRadius: BorderRadius.circular(8)),
      alignment: Alignment.center,
      child: Icon(icono, size: lado * 0.42, color: tinta.withValues(alpha: 0.55)),
    );
  }
}

// ---------------------------------------------------------------- contenido de cada capítulo

class _Contenido extends StatelessWidget {
  const _Contenido(this.k, this.fondo, this.tinta);
  final TarjetaAnual k;
  final Color fondo, tinta;

  ResumenAnual get r => k.r;
  double get t => k.t;
  bool get compacto => k.compacto;
  bool get grande => k.grande;

  @override
  Widget build(BuildContext context) => switch (k.capitulo) {
        'portada' => _portada(),
        'minutos' => _minutos(),
        'primera' => _primera(),
        'meses' => _meses(),
        'horas' => _horas(),
        'canciones' => _canciones(),
        'repetida' => _repetida(),
        'artistas' => _artistas(),
        'descubiertos' => _descubiertos(),
        'estaciones' => _estaciones(),
        'animos' => _animos(),
        'racha' => _racha(),
        'tipo' => _tipo(),
        'comunidad' => _comunidad(),
        'mezcla' => _mezcla(),
        _ => const SizedBox.shrink(),
      };

  // ---- tipografía

  /// La frase corta de arriba.
  Widget _frase(String s, {int lineas = 2}) => Text(s,
      maxLines: lineas,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: compacto ? 17 : 22, fontWeight: FontWeight.w700, height: 1.15, letterSpacing: -0.3, color: tinta));

  /// La cifra protagonista, en una línea (si no cabe, se encoge entera).
  Widget _cifra(String s, {double? tam, int? largo}) {
    final n = largo ?? s.length;
    final base = tam ??
        (n <= 3
            ? (compacto ? 96.0 : grande ? 140.0 : 128.0)
            : n <= 5
                ? (compacto ? 80.0 : grande ? 128.0 : 112.0)
                : (compacto ? 64.0 : grande ? 108.0 : 96.0));
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Text(s,
          maxLines: 1,
          softWrap: false,
          style: TextStyle(fontSize: base, fontWeight: FontWeight.w900, height: 0.95, letterSpacing: -3, color: tinta)),
    );
  }

  /// Un texto grande de varias palabras (un nombre): el tamaño sale de su palabra más larga, así nunca
  /// se parte una palabra por la mitad.
  Widget _nombreGrande(String s, {double maximo = 72, int lineas = 2}) {
    final larga = s.split(' ').fold<int>(1, (m, p) => max(m, p.length));
    final ancho = anchoLienzo - 52 - 8;
    final tam = (ancho / (larga * 0.62)).clamp(30.0, compacto ? maximo * 0.7 : maximo);
    return Text(s,
        maxLines: lineas,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: tam, fontWeight: FontWeight.w900, height: 0.98, letterSpacing: -2, color: tinta));
  }

  /// La unidad de la cifra («minutos de música»).
  Widget _unidad(String s) => Text(s,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: compacto ? 17 : 22, fontWeight: FontWeight.w800, height: 1.15, letterSpacing: -0.4, color: tinta));

  /// El detalle de abajo.
  Widget _detalle(String s, {int lineas = 2}) => Text(s,
      maxLines: lineas,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: compacto ? 13.5 : 16, fontWeight: FontWeight.w600, height: 1.3, color: tinta));

  Widget _rotulo(String s, {Color? color}) => Text(s.toUpperCase(),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900, letterSpacing: 1.4, color: color ?? tinta));

  Widget _col(List<Widget> hijos) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: hijos);

  Widget _hueco(double compactoAlto, double normal) => SizedBox(height: compacto ? compactoAlto : normal);

  /// Una caja en negativo (fondo de la tinta y letras del color del capítulo).
  Widget _negativo(Widget hijo, {EdgeInsets relleno = const EdgeInsets.all(16)}) => Container(
        width: double.infinity,
        padding: relleno,
        decoration: BoxDecoration(color: tinta, borderRadius: BorderRadius.circular(16)),
        child: DefaultTextStyle.merge(style: TextStyle(color: fondo), child: IconTheme.merge(data: IconThemeData(color: fondo), child: hijo)),
      );

  /// Una fila de ranking: el número enorme, la carátula cuadrada y el nombre.
  /// Sin [numero], solo carátula y nombre; con [lado] 0, sin carátula.
  Widget _fila(int? numero, String titulo, String sub, {String url = '', double? lado, IconData icono = Icons.music_note_rounded}) {
    final l = lado ?? (compacto ? 40.0 : grande ? 60.0 : 52.0);
    return Row(children: [
      if (numero != null)
        SizedBox(
          width: compacto ? 36 : 50,
          child: Text('$numero',
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                  fontSize: compacto ? 34 : grande ? 52 : 46, fontWeight: FontWeight.w900, height: 1, letterSpacing: -2.5, color: tinta)),
        ),
      if (l > 0) ...[
        _Caratula(url: url, lado: l, fondo: fondo, icono: icono),
        const SizedBox(width: 12),
      ],
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(titulo,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: compacto ? 14.5 : 16.5, fontWeight: FontWeight.w800, height: 1.15, color: tinta)),
          if (sub.isNotEmpty)
            Text(sub,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: compacto ? 12 : 13.5, fontWeight: FontWeight.w600, height: 1.25, color: tinta)),
        ]),
      ),
    ]);
  }

  /// Una canción suelta: carátula y título y artista al lado.
  Widget _cancion(PuestoAnual c, {double? lado, double tam = 20}) => Row(children: [
        _Caratula(url: c.miniatura, lado: lado ?? (compacto ? 56 : 76), fondo: fondo),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(c.nombre,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: compacto ? tam - 3 : tam, fontWeight: FontWeight.w900, height: 1.1, letterSpacing: -0.4, color: tinta)),
            if (c.detalle.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(c.detalle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: compacto ? 13 : 15, fontWeight: FontWeight.w600, color: tinta)),
            ],
          ]),
        ),
      ]);

  // ---- capítulos

  Widget _portada() => _col([
        _Entra(t, 0, _frase('Tu año en música')),
        const Spacer(),
        _EntraCifra(t, 1, _cifra('${r.anio}', tam: compacto ? 104 : 140)),
        _hueco(8, 14),
        _Entra(t, 2, _unidad('Así sonó tu ${r.anio}')),
        const SizedBox(height: 6),
        _Entra(
            t,
            3,
            _detalle('${milesAnual(r.minutos)} minutos · ${milesAnual(r.escuchas)} canciones · '
                '${milesAnual(r.artistasDistintos)} artistas')),
        const Spacer(flex: 2),
      ]);

  Widget _minutos() {
    final a = Curves.easeOutCubic.transform(((t - 0.1) / 0.7).clamp(0.0, 1.0));
    final n = (r.minutos * a).round();
    Widget dato(int v, String texto) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(milesAnual(v),
                    style: TextStyle(fontSize: compacto ? 22 : 30, fontWeight: FontWeight.w900, letterSpacing: -1, height: 1.05, color: tinta))),
            Text(texto, style: TextStyle(fontSize: compacto ? 12.5 : 14, fontWeight: FontWeight.w700, color: tinta)),
          ]),
        );
    return _col([
      _Entra(t, 0, _frase('Este año escuchaste')),
      const Spacer(),
      // el tamaño es el de la cifra final, así no cambia mientras cuenta
      _EntraCifra(t, 1, _cifra(milesAnual(n), largo: milesAnual(r.minutos).length)),
      _hueco(6, 10),
      _Entra(t, 2, _unidad('minutos de música')),
      const SizedBox(height: 4),
      _Entra(t, 3, _detalle('Son ${milesAnual(r.horas)} horas, en ${r.diasConMusica} ${_plural(r.diasConMusica, 'día', 'días')} con música.')),
      const Spacer(),
      _Entra(
          t,
          4,
          Row(children: [
            dato(r.escuchas, 'escuchas'),
            dato(r.cancionesDistintas, 'canciones'),
            dato(r.artistasDistintos, 'artistas'),
          ])),
      _hueco(4, 12),
    ]);
  }

  Widget _primera() {
    final p = r.primera!;
    final frase = _Entra(t, 0, _frase('El ${p.texto}${p.hora.isEmpty ? '' : ', a las ${p.hora}'}, tu año empezó con…', lineas: 3));
    if (compacto) {
      return _col([frase, const Spacer(), _Entra(t, 2, _cancion(p.cancion, lado: 84)), const Spacer()]);
    }
    return _col([
      frase,
      const Spacer(),
      _EntraCifra(t, 1, _Caratula(url: p.cancion.miniatura, lado: grande ? 220 : 172, fondo: fondo)),
      const SizedBox(height: 18),
      _Entra(
          t,
          2,
          Text(p.cancion.nombre,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: grande ? 34 : 30, fontWeight: FontWeight.w900, height: 1.02, letterSpacing: -1.2, color: tinta))),
      const SizedBox(height: 4),
      if (p.cancion.detalle.isNotEmpty) _Entra(t, 3, _detalle(p.cancion.detalle, lineas: 1)),
      const Spacer(),
    ]);
  }

  Widget _meses() {
    final tope = max(1, r.porMes.fold<int>(0, max));
    final mes = r.mesTop == 0 ? 1 : r.mesTop;
    final altoGrafico = compacto ? 70.0 : grande ? 200.0 : 140.0;
    final a = Curves.easeOutCubic.transform(((t - 0.15) / 0.7).clamp(0.0, 1.0));
    return _col([
      _Entra(t, 0, _frase('Tu mejor mes fue')),
      const Spacer(),
      _EntraCifra(t, 1, _cifra(_mayuscula(mesesAnual[mes - 1]))),
      _hueco(6, 10),
      _Entra(t, 2, _detalle('${milesAnual(r.porMes[mes - 1])} minutos de música ese mes')),
      const Spacer(),
      SizedBox(
        height: altoGrafico + 20,
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (var i = 0; i < 12; i++)
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 2.5),
                  height: max(4.0, altoGrafico * r.porMes[i] / tope * _avance(a, i ~/ 2, dura: 0.6)),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(6),
                    color: i == mes - 1 ? tinta : tinta.withValues(alpha: r.porMes[i] == 0 ? 0.1 : 0.26),
                  ),
                ),
                const SizedBox(height: 6),
                Text(mesesCortosAnual[i].substring(0, 1).toUpperCase(),
                    style: TextStyle(fontSize: 11, fontWeight: i == mes - 1 ? FontWeight.w900 : FontWeight.w700, color: tinta)),
              ]),
            ),
        ]),
      ),
    ]);
  }

  Widget _horas() {
    final m = r.horasSemana.isEmpty ? [for (var i = 0; i < 7; i++) List<int>.filled(24, 0)] : r.horasSemana;
    var tope = 1;
    final porHora = List<int>.filled(24, 0);
    for (final fila in m) {
      for (var h = 0; h < 24; h++) {
        tope = max(tope, fila[h]);
        porHora[h] += fila[h];
      }
    }
    var pico = 0;
    for (var h = 1; h < 24; h++) {
      if (porHora[h] > porHora[pico]) pico = h;
    }
    final franja = pico < 6 ? 'la madrugada' : pico < 12 ? 'la mañana' : pico < 19 ? 'la tarde' : 'la noche';
    const letras = ['L', 'M', 'X', 'J', 'V', 'S', 'D'];
    final celda = compacto ? 7.0 : grande ? 15.0 : 12.0;
    return _col([
      _Entra(t, 0, _frase('Tu hora con más música')),
      const Spacer(),
      _EntraCifra(t, 1, _cifra('${pico.toString().padLeft(2, '0')}:00')),
      _hueco(6, 10),
      _Entra(t, 2, _unidad('Lo tuyo es $franja')),
      const Spacer(),
      _Entra(
          t,
          3,
          Column(children: [
            for (var d = 0; d < 7; d++)
              Padding(
                padding: EdgeInsets.only(bottom: compacto ? 1.5 : 3),
                child: Row(children: [
                  SizedBox(
                      width: 16, child: Text(letras[d], style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: tinta))),
                  for (var h = 0; h < 24; h++)
                    Expanded(
                      child: Container(
                        height: celda,
                        margin: const EdgeInsets.symmetric(horizontal: 0.9),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(3),
                          color: m[d][h] == 0 ? tinta.withValues(alpha: 0.07) : tinta.withValues(alpha: 0.25 + 0.75 * m[d][h] / tope),
                        ),
                      ),
                    ),
                ]),
              ),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.only(left: 16),
              child: LayoutBuilder(
                builder: (_, caja) => SizedBox(
                  height: 13,
                  child: Stack(clipBehavior: Clip.none, children: [
                    for (final h in [0, 6, 12, 18, 23])
                      Positioned(
                        left: caja.maxWidth * (h + 0.5) / 24 - 10,
                        width: 20,
                        child: Text(h.toString().padLeft(2, '0'),
                            textAlign: TextAlign.center, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: tinta)),
                      ),
                  ]),
                ),
              ),
            ),
          ])),
    ]);
  }

  Widget _canciones() {
    final lista = r.topCanciones.take(compacto ? 3 : 5).toList();
    return _col([
      _Entra(t, 0, _frase('Tus canciones del año')),
      const Spacer(),
      for (final (i, c) in lista.indexed) ...[
        if (i > 0) _hueco(8, grande ? 16 : 10),
        _EntraLado(
            t,
            1 + i,
            _fila(i + 1, c.nombre,
                [if (c.detalle.isNotEmpty) c.detalle, '${c.escuchas} ${_plural(c.escuchas, 'vez', 'veces')}'].join(' · '),
                url: c.miniatura)),
      ],
      const Spacer(),
    ]);
  }

  Widget _repetida() {
    final p = r.repetidaDia!;
    return _col([
      _Entra(t, 0, _frase('En un solo día la pusiste')),
      const Spacer(),
      _EntraCifra(t, 1, _cifra('${p.cancion.escuchas}')),
      _hueco(6, 10),
      _Entra(t, 2, _unidad('${_plural(p.cancion.escuchas, 'vez', 'veces')}, el ${p.texto}')),
      const Spacer(),
      _Entra(t, 3, _cancion(p.cancion)),
      _hueco(4, 16),
    ]);
  }

  Widget _artistas() {
    final top = r.topArtistas;
    final primero = top.first;
    final resto = top.skip(1).take(compacto ? 2 : 4).toList();
    return _col([
      _Entra(t, 0, _frase('Tu artista del año')),
      const Spacer(),
      _EntraCifra(
          t,
          1,
          Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            _Caratula(url: primero.miniatura, lado: compacto ? 64 : grande ? 112 : 92, fondo: fondo, icono: Icons.person_rounded),
            const SizedBox(width: 14),
            Expanded(child: _nombreGrande(primero.nombre, maximo: 44)),
          ])),
      _hueco(6, 12),
      _Entra(t, 2, _detalle('${milesAnual(primero.escuchas)} escuchas · ${milesAnual(primero.minutos)} minutos', lineas: 1)),
      const Spacer(),
      for (final (i, a) in resto.indexed) ...[
        if (i > 0) _hueco(6, grande ? 14 : 9),
        _EntraLado(
            t,
            2 + i,
            _fila(i + 2, a.nombre, '${milesAnual(a.escuchas)} ${_plural(a.escuchas, 'escucha', 'escuchas')}',
                url: a.miniatura, lado: compacto ? 36 : grande ? 52 : 44, icono: Icons.person_rounded)),
      ],
      _hueco(2, 6),
    ]);
  }

  Widget _descubiertos() {
    final d = r.descubiertos;
    final lista = d.artistas.take(compacto ? 3 : 6).toList();
    return _col([
      _Entra(t, 0, _frase(d.primerAnio ? 'Tu primer año con Caudal: todo fue nuevo' : 'Llegaron este año y se quedaron')),
      const Spacer(),
      _EntraCifra(t, 1, _cifra('${d.total}')),
      _hueco(6, 10),
      _Entra(t, 2, _unidad(_plural(d.total, 'artista nuevo', 'artistas nuevos'))),
      const Spacer(),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final (i, a) in lista.indexed)
          _EntraLado(
              t,
              3 + i,
              Container(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  color: i == 0 ? tinta : null,
                  border: Border.all(color: tinta, width: 2),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 136),
                    child: Text(a.nombre,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: compacto ? 13.5 : 15, fontWeight: FontWeight.w900, color: i == 0 ? fondo : tinta)),
                  ),
                  Text('${milesAnual(a.minutos)} min',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: i == 0 ? fondo : tinta)),
                ]),
              )),
      ]),
      _hueco(2, 8),
    ]);
  }

  Widget _estaciones() {
    final lista = r.estaciones;
    return _col([
      _Entra(t, 0, _frase('Cada estación tuvo su canción')),
      if (!compacto) ...[
        const SizedBox(height: 4),
        _Entra(t, 0, _detalle('Hemisferio ${hemisferio(r.region)}', lineas: 1)),
      ],
      const Spacer(),
      for (final (i, e) in lista.indexed) ...[
        if (i > 0) _hueco(5, grande ? 16 : 10),
        _EntraLado(
            t,
            1 + i,
            compacto
                ? Row(children: [
                    SizedBox(width: 104, child: _rotulo(e.nombre)),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Text(e.cancion.nombre,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: tinta))),
                  ])
                : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    _rotulo(e.nombre),
                    const SizedBox(height: 4),
                    _fila(null, e.cancion.nombre, e.cancion.detalle, url: e.cancion.miniatura, lado: grande ? 52 : 44)
                  ])),
      ],
      const Spacer(),
    ]);
  }

  Widget _animos() {
    final altoBarra = compacto ? 60.0 : grande ? 190.0 : 130.0;
    final totales = [for (final m in r.animosMes) m.values.fold<int>(0, (a, b) => a + b)];
    final tope = max(1, totales.fold<int>(0, max));
    final a = Curves.easeOutCubic.transform(((t - 0.15) / 0.7).clamp(0.0, 1.0));
    const tonos = {'romantica': 1.0, 'fiesta': 0.55, 'triste': 0.25};
    const nombres = {'romantica': 'Amor', 'fiesta': 'Fiesta', 'triste': 'Melancolía'};
    final hay = r.animoDominante.isNotEmpty;
    return _col([
      _Entra(t, 0, _frase(hay ? 'Tu año fue' : 'Tu ánimo, mes a mes')),
      if (hay) ...[
        const Spacer(),
        _EntraCifra(t, 1, _cifra(r.animoTexto)),
      ],
      _hueco(6, 10),
      _Entra(t, 2, _detalle('Según los títulos de lo que escuchaste.', lineas: 1)),
      const Spacer(),
      SizedBox(
        height: altoBarra + 18,
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (var i = 0; i < 12; i++)
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                for (final animo in tonos.keys)
                  Container(
                    margin: const EdgeInsets.symmetric(horizontal: 2.5),
                    height: altoBarra * (r.animosMes.length > i ? (r.animosMes[i][animo] ?? 0) : 0) / tope * a,
                    color: tinta.withValues(alpha: tonos[animo]),
                  ),
                const SizedBox(height: 5),
                Text(mesesCortosAnual[i].substring(0, 1).toUpperCase(),
                    style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: tinta)),
              ]),
            ),
        ]),
      ),
      _hueco(6, 12),
      _Entra(
          t,
          3,
          Wrap(spacing: 14, runSpacing: 4, children: [
            for (final e in nombres.entries)
              Row(mainAxisSize: MainAxisSize.min, children: [
                Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                        color: tinta.withValues(alpha: tonos[e.key]), borderRadius: BorderRadius.circular(3), border: Border.all(color: tinta))),
                const SizedBox(width: 6),
                Text(e.value, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: tinta)),
              ]),
          ])),
    ]);
  }

  Widget _racha() {
    final d = r.diaTop;
    return _col([
      _Entra(t, 0, _frase('Tu racha más larga')),
      const Spacer(),
      _EntraCifra(t, 1, _cifra('${r.rachaMasLarga}')),
      _hueco(6, 10),
      _Entra(t, 2, _unidad(_plural(r.rachaMasLarga, 'día seguido con música', 'días seguidos con música'))),
      if (!compacto) ...[
        const SizedBox(height: 4),
        _Entra(t, 3, _detalle('Hubo música en ${r.diasConMusica} días de ${r.anio}.', lineas: 1)),
      ],
      const Spacer(),
      if (d != null)
        _Entra(
            t,
            4,
            _negativo(
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _rotulo('Tu día más musical', color: fondo),
                  const SizedBox(height: 4),
                  Text('${_mayuscula(diasSemanaAnual[d.weekday - 1])} ${textoFecha(d)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: compacto ? 18 : 22, fontWeight: FontWeight.w900, letterSpacing: -0.5, color: fondo)),
                  Text('${r.escuchasDiaTop} canciones · ${milesAnual(r.minutosDiaTop)} min',
                      maxLines: 1, style: TextStyle(fontSize: compacto ? 13 : 15, fontWeight: FontWeight.w700, color: fondo)),
                ]),
                relleno: EdgeInsets.all(compacto ? 12 : 16))),
      _hueco(2, 6),
    ]);
  }

  Widget _tipo() {
    final tipo = r.tipo;
    return _col([
      _Entra(t, 0, _frase('Este año fuiste')),
      const Spacer(),
      _EntraCifra(t, 1, _nombreGrande(tipo.nombre, maximo: 76)),
      _hueco(8, 14),
      _Entra(t, 2, _detalle(tipo.descripcion, lineas: compacto ? 2 : 3)),
      const Spacer(),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final (i, s) in tipo.senales.take(compacto ? 2 : 4).indexed)
          _EntraLado(
              t,
              3 + i,
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), border: Border.all(color: tinta, width: 2)),
                child: Text(s, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: tinta)),
              )),
      ]),
      _hueco(2, 8),
    ]);
  }

  Widget _comunidad() {
    final com = k.comunidad;
    final pedir = k.interactivo && k.compartir == null;
    // con la pregunta debajo y poca pantalla, menos filas (al contestar se ven las cinco)
    final filas = compacto || pedir ? (pedir && k._util < 570 ? 2 : 3) : 5;
    final artistas = (com?.artistas ?? const <PuestoComunidad>[]).take(filas).toList();
    final puesto = (com?.puestos.isNotEmpty ?? false) ? com!.puestos.first : null;
    final apretado = pedir && !grande;
    return _col([
      _Entra(t, 0, _frase('Lo que más sonó entre todos')),
      if (com != null && com.oyentes > 0) ...[
        const SizedBox(height: 4),
        _Entra(t, 0, _detalle('${milesAnual(com.oyentes)} personas sumaron su año', lineas: 1)),
      ],
      const Spacer(),
      for (final (i, a) in artistas.indexed) ...[
        if (i > 0) _hueco(4, pedir ? 4 : 10),
        _EntraLado(
            t,
            1 + i,
            !grande
                // sin pantalla de sobra, filas de una línea para que quepa todo
                ? Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                    SizedBox(
                        width: 34,
                        child: Text('${i + 1}',
                            style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900, height: 1, letterSpacing: -1.5, color: tinta))),
                    Expanded(
                        child: Text(a.nombre,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: tinta))),
                    Text('${milesAnual(a.oyentes)} oyentes', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: tinta)),
                  ])
                : _fila(i + 1, a.nombre, '${milesAnual(a.oyentes)} oyentes', lado: 0)),
      ],
      if (puesto != null) ...[
        _hueco(8, 16),
        _Entra(
            t,
            7,
            _negativo(
                Row(children: [
                  Icon(Icons.emoji_events_rounded, color: fondo, size: 24),
                  const SizedBox(width: 10),
                  Expanded(
                      child: Text(puesto.frase,
                          maxLines: 3, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, height: 1.2, color: fondo))),
                ]),
                relleno: const EdgeInsets.all(14))),
      ],
      if (pedir) ...[
        SizedBox(height: apretado ? 8 : 12),
        Container(
          padding: EdgeInsets.all(apretado ? 10 : 12),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: tinta, width: 2)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text('¿Sumas tu año al de todos?', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: tinta)),
            const SizedBox(height: 4),
            Text(textoPermisoComunidad, style: TextStyle(fontSize: apretado ? 10 : 10.5, height: apretado ? 1.25 : 1.3, fontWeight: FontWeight.w600, color: tinta)),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: FilledButton(
                  onPressed: k.acciones.alSumar,
                  style: FilledButton.styleFrom(
                      backgroundColor: tinta,
                      foregroundColor: fondo,
                      minimumSize: Size.fromHeight(apretado ? 36 : 40),
                      padding: EdgeInsets.zero,
                      shape: const StadiumBorder()),
                  child: const Text('Sumar mi año', style: TextStyle(fontWeight: FontWeight.w900)),
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: k.acciones.alNoSumar,
                style: TextButton.styleFrom(foregroundColor: tinta, minimumSize: Size(0, apretado ? 36 : 40)),
                child: const Text('Ahora no', style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ]),
          ]),
        ),
      ],
      const Spacer(),
    ]);
  }

  Widget _mezcla() {
    final n = pistasParaMezcla(r).length;
    final portadas = r.topPistas.take(compacto ? 4 : grande ? 6 : 4).toList();
    final lado = compacto ? 52.0 : grande ? 96.0 : 68.0;
    return _col([
      _Entra(t, 0, _frase('Tu año mezclado')),
      const Spacer(),
      _EntraCifra(t, 1, _cifra('$n', tam: compacto ? 80 : grande ? 140 : 104)),
      _hueco(4, 8),
      _Entra(t, 2, _unidad('favoritas, sin pausas')),
      if (!compacto) ...[
        const SizedBox(height: 4),
        _Entra(t, 2, _detalle('El DJ de Caudal las une como en una pista de baile.')),
      ],
      const Spacer(),
      Wrap(spacing: 10, runSpacing: 10, children: [
        for (final (i, p) in portadas.indexed)
          _EntraLado(t, 3 + i, _Caratula(url: '${p['miniatura'] ?? ''}', lado: lado, fondo: fondo)),
      ]),
      if (k.interactivo) ...[
        _hueco(10, 18),
        _Entra(
            t,
            4,
            FilledButton.icon(
              onPressed: k.acciones.alMezclar,
              icon: const Icon(Icons.album_rounded, size: 18),
              label: const Text('Mezclar mi año', style: TextStyle(fontWeight: FontWeight.w900)),
              style: FilledButton.styleFrom(
                  backgroundColor: tinta,
                  foregroundColor: fondo,
                  minimumSize: const Size(0, 46),
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  shape: const StadiumBorder()),
            )),
      ],
      _hueco(2, 6),
    ]);
  }
}

// ---------------------------------------------------------------- el cierre: «Tu resumen»

/// En la pantalla, el cierre es la tarjeta «Tu resumen» (9:16) sobre su propio color, con la línea
/// discreta para quien no es donador.
class _MarcoCierre extends StatelessWidget {
  const _MarcoCierre({required this.k, required this.tinta});
  final TarjetaAnual k;
  final Color tinta;

  @override
  Widget build(BuildContext context) {
    final linea = !k.donador && k.extrasDonador > 0;
    final a = _avance(k.t, 0, dura: 0.6);
    return Column(children: [
      Expanded(
        child: Center(
          child: Opacity(
            opacity: a,
            child: Transform.translate(
              offset: Offset(0, 40 * (1 - a)),
              child: Transform.rotate(
                angle: -0.06 * (1 - a),
                child: AspectRatio(
                  aspectRatio: anchoLienzo / altoHistoria,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: FittedBox(fit: BoxFit.contain, child: TarjetaResumen(k: k, alto: altoHistoria)),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      if (linea) ...[
        const SizedBox(height: 12),
        GestureDetector(
          onTap: k.acciones.alDonar,
          child: Text('Los donadores ven ${k.extrasDonador} capítulos más y lo pueden guardar en video.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: tinta, decoration: TextDecoration.underline, decorationColor: tinta)),
        ),
      ],
    ]);
  }
}

/// La tarjeta para compartir: top 5 de artistas y de canciones, minutos, género y el resto del año en
/// un solo color, con la marca discreta. Es la imagen que se exporta del cierre.
class TarjetaResumen extends StatelessWidget {
  const TarjetaResumen({super.key, required this.k, required this.alto});
  final TarjetaAnual k;
  final double alto;

  bool get compacto => alto < 500;

  @override
  Widget build(BuildContext context) {
    const fondo = colorTarjetaResumen;
    final tinta = tintaSobre(fondo);
    final r = k.r;
    final n = compacto ? 3 : 5;
    final genero = generoDelAnio(r);
    final datos = <(String, String)>[
      ('Minutos', milesAnual(r.minutos)),
      if (genero != null) ('Género', genero),
      ('Tipo', r.tipo.nombre),
      ('Racha', '${r.rachaMasLarga} ${_plural(r.rachaMasLarga, 'día', 'días')}'),
      if (genero == null) ('Días con música', '${r.diasConMusica}'),
    ];
    final portada = r.cancionTop?.miniatura ?? '';

    Widget lista(String titulo, List<String> nombres) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(titulo.toUpperCase(), style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, letterSpacing: 1.3, color: tinta)),
          SizedBox(height: compacto ? 4 : 8),
          for (final (i, nombre) in nombres.take(n).indexed)
            Padding(
              padding: EdgeInsets.only(bottom: compacto ? 2 : 5),
              child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                SizedBox(
                    width: 18,
                    child: Text('${i + 1}', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: tinta))),
                Expanded(
                    child: Text(nombre,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: compacto ? 13 : 14, fontWeight: FontWeight.w800, color: tinta))),
              ]),
            ),
        ]);

    Widget dato((String, String) d) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(d.$1.toUpperCase(), style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, letterSpacing: 1.3, color: tinta)),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(d.$2,
                maxLines: 1,
                style: TextStyle(fontSize: compacto ? 20 : 24, fontWeight: FontWeight.w900, letterSpacing: -0.8, height: 1.15, color: tinta)),
          ),
        ]);

    return SizedBox(
      width: anchoLienzo,
      height: alto,
      child: ClipRect(
        child: ColoredBox(
          color: fondo,
          child: CustomPaint(
            painter: _Formas('resumen', fondo, k.interactivo ? 1 : k.t, k.fase),
            child: Padding(
              padding: compacto ? const EdgeInsets.fromLTRB(22, 18, 22, 14) : const EdgeInsets.fromLTRB(26, 24, 26, 20),
              child: DefaultTextStyle.merge(
                style: TextStyle(color: tinta, fontSize: 14, height: 1.2, decoration: TextDecoration.none),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _Cabecera(anio: r.anio, donador: k.donador, tinta: tinta),
                  SizedBox(height: compacto ? 10 : 22),
                  if (compacto)
                    Text('Tu resumen',
                        style: TextStyle(fontSize: 30, fontWeight: FontWeight.w900, height: 1, letterSpacing: -1.5, color: tinta))
                  else
                    Row(children: [
                      _Caratula(url: portada, lado: 112, fondo: fondo),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Text('Tu\nresumen',
                            maxLines: 2,
                            style: TextStyle(fontSize: 46, fontWeight: FontWeight.w900, height: 0.95, letterSpacing: -2.5, color: tinta)),
                      ),
                    ]),
                  const Spacer(),
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(child: lista('Top artistas', [for (final a in r.topArtistas) a.nombre])),
                    const SizedBox(width: 14),
                    Expanded(child: lista('Top canciones', [for (final c in r.topCanciones) c.nombre])),
                  ]),
                  const Spacer(),
                  if (compacto)
                    Row(children: [for (final d in datos.take(3)) Expanded(child: dato(d))])
                  else ...[
                    Row(children: [Expanded(child: dato(datos[0])), const SizedBox(width: 14), Expanded(child: dato(datos[1]))]),
                    const SizedBox(height: 14),
                    Row(children: [Expanded(child: dato(datos[2])), const SizedBox(width: 14), Expanded(child: dato(datos[3]))]),
                  ],
                  const Spacer(),
                  _Pie(tinta: tinta),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
