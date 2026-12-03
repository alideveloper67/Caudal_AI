import 'dart:math';

import 'package:flutter/material.dart';

import '../../nucleo/resumen_anual.dart';
import '../../nucleo/resumen_comunidad.dart';
import '../comunes.dart';

/// Los capítulos de «Tu año en Caudal». Cada uno se diseña sobre un lienzo de 360 de ancho y sabe
/// acomodarse en vertical (360x640, historia) o en cuadrado (360x360, versión compacta: menos filas
/// y gráficos más bajos). Así la tarjeta sale exacta a 1080x1920 o 1080x1080 al exportarla (x3).
///
/// [t] va de 0 a 1 y mueve la entrada de cada pieza (con «quitar animaciones» llega ya en 1).
/// Mismo sistema visual que la versión de escritorio (escritorio/descargador/ui/anio_caudal.py).

const anchoLienzo = 360.0;
const altoHistoria = 640.0;
const altoCuadrada = 360.0;

const fondoAnual = Color(0xFF0B0E14);
const _blanco = Colors.white;

/// Los colores de cada capítulo: (principal, secundario).
const coloresCapitulo = <String, (Color, Color)>{
  'portada': (Color(0xFF22D3EE), Color(0xFF7C5CFF)),
  'minutos': (Color(0xFF22D3EE), Color(0xFF22D3EE)),
  'primera': (Color(0xFFFFB443), Color(0xFFFFB443)),
  'meses': (Color(0xFF2BD576), Color(0xFF2BD576)),
  'horas': (Color(0xFF7C5CFF), Color(0xFF7C5CFF)),
  'canciones': (Color(0xFFFF5C8A), Color(0xFFFF5C8A)),
  'repetida': (Color(0xFFFF7A45), Color(0xFFFF7A45)),
  'artistas': (Color(0xFF7C5CFF), Color(0xFF7C5CFF)),
  'descubiertos': (Color(0xFF2BD576), Color(0xFF2BD576)),
  'estaciones': (Color(0xFFFFB443), Color(0xFFFFB443)),
  'animos': (Color(0xFFC4B5FD), Color(0xFFC4B5FD)),
  'racha': (Color(0xFFFFB443), Color(0xFFFFB443)),
  'tipo': (Color(0xFFF472B6), Color(0xFF22D3EE)),
  'comunidad': (Color(0xFF22D3EE), Color(0xFF22D3EE)),
  'mezcla': (Color(0xFFFF5C8A), Color(0xFFFF5C8A)),
  'cierre': (Color(0xFF22D3EE), Color(0xFFF472B6)),
};

const coloresAnimo = {'triste': Color(0xFF67E8F9), 'fiesta': Color(0xFFFFB443), 'romantica': Color(0xFFF472B6)};
const _nombresAnimo = {'triste': 'Melancolía', 'fiesta': 'Fiesta', 'romantica': 'Amor'};
const oroAnual = [Color(0xFFF6E7B0), Color(0xFFC9A24A), Color(0xFF8C6A1F), Color(0xFFE9D18A)];
const _degradadoAnio = [Color(0xFF34D399), Color(0xFF22D3EE), Color(0xFFF472B6)];
const _colorEstacion = {
  'verano': Color(0xFFFFB443),
  'otono': Color(0xFFFF7A45),
  'invierno': Color(0xFF67E8F9),
  'primavera': Color(0xFF2BD576),
};

/// Lo que la tarjeta puede hacer cuando se ve en la pantalla (en las imágenes exportadas no hay botones).
class AccionesAnual {
  const AccionesAnual({this.alMezclar, this.alSumar, this.alNoSumar, this.alDonar});
  final VoidCallback? alMezclar;
  final VoidCallback? alSumar;
  final VoidCallback? alNoSumar;
  final VoidCallback? alDonar;
}

/// Una tarjeta del año: el marco (fondo, cabecera, pie y, para donadores, el acabado dorado) y el
/// contenido del capítulo [capitulo].
class TarjetaAnual extends StatelessWidget {
  const TarjetaAnual({
    super.key,
    required this.capitulo,
    required this.r,
    this.alto = altoHistoria,
    this.t = 1,
    this.donador = false,
    this.comunidad,
    this.compartir,
    this.interactivo = false,
    this.acciones = const AccionesAnual(),
    this.extrasDonador = 0,
  });

  final String capitulo;
  final ResumenAnual r;
  final double alto;
  final double t;
  final bool donador;
  final ComunidadAnual? comunidad;

  /// ¿Eligió sumar su año a la comunidad? (null: aún no se le preguntó).
  final bool? compartir;
  final bool interactivo;
  final AccionesAnual acciones;

  /// Cuántos capítulos más vería siendo donador (para la línea discreta del cierre).
  final int extrasDonador;

  bool get compacto => alto < 500;

  @override
  Widget build(BuildContext context) {
    final (c1, c2) = coloresCapitulo[capitulo] ?? coloresCapitulo['portada']!;
    final relleno = compacto ? const EdgeInsets.fromLTRB(22, 18, 22, 12) : const EdgeInsets.fromLTRB(26, 26, 26, 18);
    return SizedBox(
      width: anchoLienzo,
      height: alto,
      child: ClipRRect(
        // en pantalla, con esquinas redondas; la imagen exportada, a sangre (sin esquinas transparentes)
        borderRadius: BorderRadius.circular(interactivo ? (compacto ? 18 : 24) : 0),
        child: CustomPaint(
          painter: _FondoAnual(c1, c2, donador),
          child: Padding(
            padding: relleno,
            child: DefaultTextStyle.merge(
              style: const TextStyle(color: _blanco, fontSize: 14, height: 1.25, decoration: TextDecoration.none),
              child: Column(children: [
                _cabecera(),
                SizedBox(height: compacto ? 8 : 14),
                Expanded(child: SizedBox(width: double.infinity, child: _Contenido(this, c1, c2))),
                SizedBox(height: compacto ? 6 : 10),
                _pie(),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _cabecera() => Row(children: [
        Expanded(
          child: Text('TU AÑO EN CAUDAL · ${r.anio}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 1.6, color: _blanco.withValues(alpha: 0.6))),
        ),
        if (donador) const _PildoraDonador(),
      ]);

  Widget _pie() => Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Image.asset('assets/logo/caudal.png', width: 16, height: 16, errorBuilder: (_, _, _) => const SizedBox(width: 16)),
        const SizedBox(width: 6),
        Text('Caudal', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900, color: _blanco.withValues(alpha: 0.85))),
      ]);
}

class _PildoraDonador extends StatelessWidget {
  const _PildoraDonador();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: oroAnual[1].withValues(alpha: 0.7), width: 0.8),
          color: oroAnual[2].withValues(alpha: 0.18),
        ),
        child: ShaderMask(
          shaderCallback: (b) => const LinearGradient(colors: oroAnual).createShader(b),
          child: const Text('EDICIÓN DONADOR',
              style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w900, letterSpacing: 1.3, color: _blanco)),
        ),
      );
}

/// Fondo oscuro con dos luces suaves del color del capítulo y, para donadores, un hilo dorado.
class _FondoAnual extends CustomPainter {
  _FondoAnual(this.c1, this.c2, this.oro);
  final Color c1, c2;
  final bool oro;

  @override
  void paint(Canvas canvas, Size s) {
    canvas.drawRect(Offset.zero & s, Paint()..color = fondoAnual);
    void luz(Offset centro, double radio, Color c, double alfa) {
      canvas.drawCircle(
          centro,
          radio,
          Paint()
            ..shader = RadialGradient(colors: [c.withValues(alpha: alfa), c.withValues(alpha: 0)])
                .createShader(Rect.fromCircle(center: centro, radius: radio)));
    }

    luz(Offset(s.width * 0.92, s.height * 0.06), s.width * 0.85, c1, 0.34);
    luz(Offset(s.width * 0.05, s.height * 0.96), s.width * 0.9, c2, 0.22);
    if (oro) {
      final r = RRect.fromRectAndRadius((Offset.zero & s).deflate(7), const Radius.circular(18));
      canvas.drawRRect(
          r,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..shader = LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [for (final c in oroAnual) c.withValues(alpha: 0.55)])
                .createShader(Offset.zero & s));
    }
  }

  @override
  bool shouldRepaint(_FondoAnual o) => o.c1 != c1 || o.c2 != c2 || o.oro != oro;
}

// ---------------------------------------------------------------- piezas

/// Una pieza que entra (sube y aparece) cuando le toca según [t].
class _Entra extends StatelessWidget {
  const _Entra(this.t, this.i, this.child);
  final double t;
  final int i;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final a = Curves.easeOutCubic.transform(((t - i * 0.08) / 0.5).clamp(0.0, 1.0));
    if (a >= 1) return child;
    return Opacity(opacity: a, child: Transform.translate(offset: Offset(0, 14 * (1 - a)), child: child));
  }
}

Widget _kicker(String t, Color c) => Text(t.toUpperCase(),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: 1.8, color: c));

Widget _titulo(String t, {double tam = 26, int lineas = 2, TextAlign alinear = TextAlign.left}) => Text(t,
    maxLines: lineas,
    overflow: TextOverflow.ellipsis,
    textAlign: alinear,
    style: TextStyle(fontSize: tam, fontWeight: FontWeight.w900, height: 1.08, letterSpacing: -0.4, color: _blanco));

Widget _tenue(String t, {double tam = 13.5, int lineas = 2, TextAlign alinear = TextAlign.left, double alfa = 0.72}) => Text(t,
    maxLines: lineas,
    overflow: TextOverflow.ellipsis,
    textAlign: alinear,
    style: TextStyle(fontSize: tam, fontWeight: FontWeight.w600, color: _blanco.withValues(alpha: alfa), height: 1.3));

Widget _degradado(String t, List<Color> colores, double tam, {TextAlign alinear = TextAlign.left}) => ShaderMask(
      shaderCallback: (b) => LinearGradient(colors: colores).createShader(b),
      child: Text(t,
          maxLines: 1,
          softWrap: false,
          textAlign: alinear,
          style: TextStyle(fontSize: tam, fontWeight: FontWeight.w900, height: 1.0, letterSpacing: -2, color: _blanco)),
    );

String _plural(int n, String uno, String varios) => n == 1 ? uno : varios;

Widget _caja(Widget hijo, {EdgeInsets relleno = const EdgeInsets.all(14)}) => Container(
      padding: relleno,
      decoration: BoxDecoration(
        color: _blanco.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _blanco.withValues(alpha: 0.09)),
      ),
      child: hijo,
    );

/// Una fila de canción: portada, título y artista, y un dato a la derecha.
Widget _filaCancion(PuestoAnual c, {String? numero, String dato = '', double lado = 44, Color? colorNumero}) => Row(children: [
      if (numero != null)
        SizedBox(
            width: 26,
            child: Text(numero, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: colorNumero ?? _blanco))),
      Portada(url: c.miniatura, lado: lado, radio: 8),
      const SizedBox(width: 10),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(c.nombre, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800)),
          if (c.detalle.isNotEmpty)
            Text(c.detalle,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: _blanco.withValues(alpha: 0.65))),
        ]),
      ),
      if (dato.isNotEmpty) ...[
        const SizedBox(width: 8),
        Text(dato, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _blanco.withValues(alpha: 0.75))),
      ],
    ]);

// ---------------------------------------------------------------- contenido de cada capítulo

class _Contenido extends StatelessWidget {
  const _Contenido(this.k, this.c1, this.c2);
  final TarjetaAnual k;
  final Color c1, c2;

  ResumenAnual get r => k.r;
  double get t => k.t;
  bool get compacto => k.compacto;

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
        _ => _cierre(),
      };

  List<Color> get _colAnio => k.donador ? oroAnual : _degradadoAnio;

  Widget _portada() => Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
        _Entra(t, 0, _kicker('Tu año en música', c1)),
        SizedBox(height: compacto ? 4 : 8),
        _Entra(t, 1, FittedBox(fit: BoxFit.scaleDown, child: _degradado('${r.anio}', _colAnio, compacto ? 96 : 118))),
        SizedBox(height: compacto ? 8 : 16),
        _Entra(t, 2, _titulo('Así sonó tu ${r.anio}', tam: compacto ? 22 : 28)),
        const SizedBox(height: 8),
        _Entra(
            t,
            3,
            _tenue('${milesAnual(r.minutos)} minutos · ${milesAnual(r.escuchas)} canciones · '
                '${milesAnual(r.artistasDistintos)} artistas')),
      ]);

  Widget _minutos() {
    final a = Curves.easeOutCubic.transform(((t - 0.1) / 0.7).clamp(0.0, 1.0));
    final n = (r.minutos * a).round();
    Widget dato(int v, String texto) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(milesAnual(v), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900))),
            Text(texto, style: TextStyle(fontSize: 12, color: _blanco.withValues(alpha: 0.7), fontWeight: FontWeight.w600)),
          ]),
        );
    return Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
      _Entra(t, 0, _kicker('Minutos', c1)),
      const SizedBox(height: 6),
      _Entra(t, 1, FittedBox(fit: BoxFit.scaleDown, child: _degradado(milesAnual(n), [_blanco, c1], compacto ? 64 : 80))),
      _Entra(t, 2, const Text('minutos de música', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800))),
      SizedBox(height: compacto ? 6 : 14),
      _Entra(t, 3, _tenue('Son ${milesAnual(r.horas)} horas, en ${r.diasConMusica} ${_plural(r.diasConMusica, 'día', 'días')} con música.')),
      SizedBox(height: compacto ? 12 : 26),
      _Entra(
          t,
          4,
          Row(children: [
            dato(r.escuchas, 'escuchas'),
            dato(r.cancionesDistintas, 'canciones'),
            dato(r.artistasDistintos, 'artistas'),
          ])),
    ]);
  }

  Widget _primera() {
    final p = r.primera!;
    final lado = compacto ? 92.0 : 168.0;
    return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: compacto ? CrossAxisAlignment.start : CrossAxisAlignment.center,
        children: [
          _Entra(t, 0, _kicker('Tu primera escucha', c1)),
          const SizedBox(height: 8),
          _Entra(
              t,
              1,
              _titulo('El ${p.texto}${p.hora.isEmpty ? '' : ', a las ${p.hora}'}, tu año empezó con…',
                  tam: compacto ? 18 : 22, alinear: compacto ? TextAlign.left : TextAlign.center, lineas: 3)),
          SizedBox(height: compacto ? 10 : 22),
          if (compacto)
            _Entra(t, 2, _filaCancion(p.cancion, lado: 64))
          else ...[
            _Entra(
                t,
                2,
                DecoratedBox(
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), boxShadow: [
                    BoxShadow(color: c1.withValues(alpha: 0.28), blurRadius: 34, offset: const Offset(0, 10)),
                  ]),
                  child: Portada(url: p.cancion.miniatura, lado: lado, radio: 16),
                )),
            const SizedBox(height: 16),
            _Entra(t, 3, _titulo(p.cancion.nombre, tam: 22, alinear: TextAlign.center)),
            _Entra(t, 3, _tenue(p.cancion.detalle, alinear: TextAlign.center, lineas: 1)),
          ],
        ]);
  }

  Widget _meses() {
    final tope = max(1, r.porMes.fold<int>(0, max));
    final mes = r.mesTop == 0 ? 1 : r.mesTop;
    final altoGrafico = compacto ? 110.0 : 230.0;
    final a = Curves.easeOutCubic.transform(((t - 0.15) / 0.7).clamp(0.0, 1.0));
    return Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
      _Entra(t, 0, _kicker('Mes a mes', c1)),
      const SizedBox(height: 6),
      _Entra(t, 1, _titulo('Tu mejor mes fue ${mesesAnual[mes - 1]}', tam: compacto ? 21 : 26)),
      const SizedBox(height: 4),
      _Entra(t, 1, _tenue('${milesAnual(r.porMes[mes - 1])} minutos ese mes')),
      SizedBox(height: compacto ? 12 : 26),
      SizedBox(
        height: altoGrafico + 20,
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (var i = 0; i < 12; i++)
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  height: max(3.0, altoGrafico * r.porMes[i] / tope * a),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(5),
                    color: i == mes - 1 ? c1 : _blanco.withValues(alpha: r.porMes[i] == 0 ? 0.08 : 0.28),
                  ),
                ),
                const SizedBox(height: 6),
                Text(mesesCortosAnual[i].substring(0, 1).toUpperCase(),
                    style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: i == mes - 1 ? c1 : _blanco.withValues(alpha: 0.55))),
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
    final celda = compacto ? 9.0 : 11.0;
    return Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
      _Entra(t, 0, _kicker('Tus horas', c1)),
      const SizedBox(height: 6),
      _Entra(t, 1, _titulo('Lo tuyo es $franja', tam: compacto ? 21 : 26)),
      const SizedBox(height: 4),
      _Entra(t, 1, _tenue('Tu hora con más música: las ${pico.toString().padLeft(2, '0')}:00')),
      SizedBox(height: compacto ? 10 : 22),
      _Entra(
          t,
          2,
          Column(children: [
            for (var d = 0; d < 7; d++)
              Padding(
                padding: EdgeInsets.only(bottom: compacto ? 1.5 : 2.5),
                child: Row(children: [
                  SizedBox(
                      width: 16,
                      child: Text(letras[d],
                          style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: _blanco.withValues(alpha: 0.55)))),
                  for (var h = 0; h < 24; h++)
                    Expanded(
                      child: Container(
                        height: celda,
                        margin: const EdgeInsets.symmetric(horizontal: 0.8),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(2.5),
                          color: m[d][h] == 0 ? _blanco.withValues(alpha: 0.05) : c1.withValues(alpha: 0.22 + 0.78 * m[d][h] / tope),
                        ),
                      ),
                    ),
                ]),
              ),
            const SizedBox(height: 4),
            // las horas, cada una debajo de su columna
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
                            textAlign: TextAlign.center, style: TextStyle(fontSize: 9.5, color: _blanco.withValues(alpha: 0.5))),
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
    return Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
      _Entra(t, 0, _kicker('Tus canciones', c1)),
      const SizedBox(height: 6),
      _Entra(t, 1, _titulo('Las que más sonaron', tam: compacto ? 21 : 26)),
      SizedBox(height: compacto ? 10 : 20),
      for (final (i, c) in lista.indexed)
        _Entra(
            t,
            2 + i,
            Padding(
              padding: EdgeInsets.only(bottom: compacto ? 8 : 12),
              child: _filaCancion(c,
                  numero: '${i + 1}',
                  colorNumero: i == 0 ? c1 : null,
                  lado: compacto ? 38 : 46,
                  dato: '${c.escuchas} ${_plural(c.escuchas, 'vez', 'veces')}'),
            )),
    ]);
  }

  Widget _repetida() {
    final p = r.repetidaDia!;
    return Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
      _Entra(t, 0, _kicker('En repetición', c1)),
      const SizedBox(height: 6),
      _Entra(t, 1, _degradado('${p.cancion.escuchas} veces', [_blanco, c1], compacto ? 54 : 72)),
      const SizedBox(height: 6),
      _Entra(t, 2, _tenue('en un solo día: el ${p.texto}. Hay canciones que no se sueltan.', tam: 15)),
      SizedBox(height: compacto ? 12 : 30),
      _Entra(t, 3, _caja(_filaCancion(p.cancion, lado: compacto ? 48 : 64))),
    ]);
  }

  Widget _artistas() {
    final top = r.topArtistas;
    final primero = top.first;
    final resto = top.skip(1).take(compacto ? 2 : 4).toList();
    final tope = max(1, primero.escuchas);
    return Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
      _Entra(t, 0, _kicker('Tus artistas', c1)),
      const SizedBox(height: 6),
      _Entra(
          t,
          1,
          Row(children: [
            Portada(url: primero.miniatura, lado: compacto ? 56 : 84, circulo: true, icono: Icons.person_rounded),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _tenue('Tu artista del año', tam: 12.5, lineas: 1),
                _titulo(primero.nombre, tam: compacto ? 22 : 28),
                _tenue('${milesAnual(primero.escuchas)} escuchas · ${milesAnual(primero.minutos)} min', tam: 12.5, lineas: 1),
              ]),
            ),
          ])),
      SizedBox(height: compacto ? 12 : 26),
      for (final (i, a) in resto.indexed)
        _Entra(
            t,
            2 + i,
            Padding(
              padding: EdgeInsets.only(bottom: compacto ? 7 : 12),
              child: Row(children: [
                SizedBox(width: 26, child: Text('${i + 2}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900))),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(a.nombre, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                          value: a.escuchas / tope, minHeight: 5, color: c1, backgroundColor: _blanco.withValues(alpha: 0.1)),
                    ),
                  ]),
                ),
                const SizedBox(width: 10),
                Text(milesAnual(a.escuchas), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _blanco.withValues(alpha: 0.7))),
              ]),
            )),
    ]);
  }

  Widget _descubiertos() {
    final d = r.descubiertos;
    final lista = d.artistas.take(compacto ? 4 : 6).toList();
    return Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
      _Entra(t, 0, _kicker('Descubrimientos', c1)),
      const SizedBox(height: 6),
      _Entra(
          t,
          1,
          _titulo(d.primerAnio ? 'Tu primer año con Caudal' : '${d.total} ${_plural(d.total, 'artista nuevo', 'artistas nuevos')}',
              tam: compacto ? 21 : 28)),
      const SizedBox(height: 4),
      _Entra(
          t,
          1,
          _tenue(d.primerAnio
              ? 'Todo fue descubrimiento. Estos fueron los que más sonaron.'
              : 'Llegaron este año y se quedaron. Los que más sonaron:')),
      SizedBox(height: compacto ? 10 : 22),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final (i, a) in lista.indexed)
          _Entra(
              t,
              2 + i,
              Container(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  color: c1.withValues(alpha: i == 0 ? 0.22 : 0.1),
                  border: Border.all(color: c1.withValues(alpha: 0.35)),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 140),
                    child: Text(a.nombre, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
                  ),
                  Text('${milesAnual(a.minutos)} min', style: TextStyle(fontSize: 11.5, color: _blanco.withValues(alpha: 0.7))),
                ]),
              )),
      ]),
    ]);
  }

  Widget _estaciones() {
    final lista = r.estaciones;
    return Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
      _Entra(t, 0, _kicker('Tus estaciones', c1)),
      const SizedBox(height: 6),
      _Entra(t, 1, _titulo('Cada estación tuvo su canción', tam: compacto ? 20 : 26)),
      if (!compacto) ...[
        const SizedBox(height: 4),
        _Entra(t, 1, _tenue('Estaciones del hemisferio ${hemisferio(r.region)}', tam: 12.5, lineas: 1)),
      ],
      SizedBox(height: compacto ? 8 : 20),
      for (final (i, e) in lista.indexed)
        _Entra(
            t,
            2 + i,
            Padding(
              padding: EdgeInsets.only(bottom: compacto ? 5 : 12),
              child: Row(children: [
                SizedBox(
                  width: compacto ? 74 : 84,
                  child: Text(e.nombre,
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: _colorEstacion[e.clave] ?? c1)),
                ),
                Expanded(child: _filaCancion(e.cancion, lado: compacto ? 30 : 42)),
              ]),
            )),
    ]);
  }

  Widget _animos() {
    final altoBarra = compacto ? 100.0 : 200.0;
    final totales = [for (final m in r.animosMes) m.values.fold<int>(0, (a, b) => a + b)];
    final tope = max(1, totales.fold<int>(0, max));
    final a = Curves.easeOutCubic.transform(((t - 0.15) / 0.7).clamp(0.0, 1.0));
    final titulo = r.animoDominante.isEmpty ? 'Tu ánimo, mes a mes' : 'Un año ${r.animoTexto}';
    return Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
      _Entra(t, 0, _kicker('Tu ánimo', c1)),
      const SizedBox(height: 6),
      _Entra(t, 1, _titulo(titulo, tam: compacto ? 21 : 26)),
      const SizedBox(height: 4),
      _Entra(t, 1, _tenue('Según lo que dicen los títulos de lo que escuchaste.', tam: 12.5)),
      SizedBox(height: compacto ? 10 : 22),
      SizedBox(
        height: altoBarra + 18,
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (var i = 0; i < 12; i++)
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                for (final animo in const ['romantica', 'fiesta', 'triste'])
                  Container(
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    height: altoBarra * (r.animosMes.length > i ? (r.animosMes[i][animo] ?? 0) : 0) / tope * a,
                    color: coloresAnimo[animo],
                  ),
                const SizedBox(height: 5),
                Text(mesesCortosAnual[i].substring(0, 1).toUpperCase(),
                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: _blanco.withValues(alpha: 0.55))),
              ]),
            ),
        ]),
      ),
      SizedBox(height: compacto ? 6 : 14),
      _Entra(
          t,
          3,
          Wrap(spacing: 14, children: [
            for (final e in _nombresAnimo.entries)
              Row(mainAxisSize: MainAxisSize.min, children: [
                Container(width: 9, height: 9, decoration: BoxDecoration(color: coloresAnimo[e.key], shape: BoxShape.circle)),
                const SizedBox(width: 5),
                Text(e.value, style: TextStyle(fontSize: 11.5, color: _blanco.withValues(alpha: 0.75))),
              ]),
          ])),
    ]);
  }

  Widget _racha() {
    final d = r.diaTop;
    return Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
      _Entra(t, 0, _kicker('Tu racha', c1)),
      _Entra(t, 1, _degradado('${r.rachaMasLarga}', [_blanco, c1], compacto ? 74 : 104)),
      _Entra(
          t,
          2,
          Text(_plural(r.rachaMasLarga, 'día seguido con música', 'días seguidos con música'),
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800))),
      SizedBox(height: compacto ? 12 : 30),
      if (d != null)
        _Entra(
            t,
            3,
            _caja(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _kicker('Tu día más musical', _blanco.withValues(alpha: 0.6)),
              const SizedBox(height: 4),
              Text('${diasSemanaAnual[d.weekday - 1]} ${textoFecha(d)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
              _tenue('${r.escuchasDiaTop} canciones · ${milesAnual(r.minutosDiaTop)} min', tam: 13, lineas: 1),
            ]))),
      if (!compacto) ...[
        const SizedBox(height: 16),
        _Entra(t, 4, _tenue('Hubo música en ${r.diasConMusica} días de ${r.anio}.')),
      ],
    ]);
  }

  Widget _tipo() {
    final tipo = r.tipo;
    return Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
      _Entra(t, 0, _kicker('Tu tipo de oyente', c1)),
      const SizedBox(height: 8),
      _Entra(t, 1, _tenue('Este año fuiste', tam: 16, lineas: 1, alfa: 0.8)),
      _Entra(t, 2, FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: _degradado(tipo.nombre, [c1, c2], compacto ? 38 : 46))),
      SizedBox(height: compacto ? 6 : 12),
      _Entra(t, 3, _tenue(tipo.descripcion, tam: compacto ? 13.5 : 15.5, lineas: 3, alfa: 0.85)),
      SizedBox(height: compacto ? 10 : 24),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final (i, s) in tipo.senales.indexed)
          _Entra(
              t,
              4 + i,
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  color: _blanco.withValues(alpha: 0.07),
                  border: Border.all(color: (i.isEven ? c1 : c2).withValues(alpha: 0.45)),
                ),
                child: Text(s, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
              )),
      ]),
    ]);
  }

  Widget _comunidad() {
    final com = k.comunidad;
    final pedir = k.interactivo && k.compartir == null;
    final artistas = (com?.artistas ?? const <PuestoComunidad>[]).take(compacto || pedir ? 3 : 5).toList();
    final puesto = (com?.puestos.isNotEmpty ?? false) ? com!.puestos.first : null;
    return Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
      _Entra(t, 0, _kicker('El año de Caudal', c1)),
      const SizedBox(height: 6),
      _Entra(t, 1, _titulo('Lo que más sonó entre todos', tam: compacto ? 20 : 26)),
      if (com != null && com.oyentes > 0) _Entra(t, 1, _tenue('Entre ${milesAnual(com.oyentes)} personas que sumaron su año', tam: 12.5, lineas: 1)),
      SizedBox(height: compacto ? 8 : 16),
      for (final (i, a) in artistas.indexed)
        _Entra(
            t,
            2 + i,
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(children: [
                SizedBox(width: 24, child: Text('${i + 1}', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: i == 0 ? c1 : _blanco))),
                Expanded(child: Text(a.nombre, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800))),
                Text('${milesAnual(a.oyentes)} oyentes', style: TextStyle(fontSize: 11.5, color: _blanco.withValues(alpha: 0.65))),
              ]),
            )),
      if (puesto != null) ...[
        SizedBox(height: compacto ? 4 : 12),
        _Entra(
            t,
            7,
            _caja(
                Row(children: [
                  Icon(Icons.emoji_events_rounded, color: c1, size: 22),
                  const SizedBox(width: 10),
                  Expanded(child: Text(puesto.frase, maxLines: 3, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800))),
                ]),
                relleno: const EdgeInsets.all(12))),
      ],
      if (pedir) ...[
        const SizedBox(height: 10),
        _caja(
            Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              const Text('¿Sumas tu año al de todos?', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900)),
              const SizedBox(height: 4),
              Text(textoPermisoComunidad, style: TextStyle(fontSize: 10.5, height: 1.3, color: _blanco.withValues(alpha: 0.75))),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: FilledButton(
                    onPressed: k.acciones.alSumar,
                    style: FilledButton.styleFrom(
                        backgroundColor: c1,
                        foregroundColor: const Color(0xFF03222B),
                        minimumSize: const Size.fromHeight(36),
                        padding: EdgeInsets.zero,
                        shape: const StadiumBorder()),
                    child: const Text('Sumar mi año', style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: k.acciones.alNoSumar,
                  style: TextButton.styleFrom(foregroundColor: _blanco, minimumSize: const Size(0, 36)),
                  child: const Text('Ahora no'),
                ),
              ]),
            ]),
            relleno: const EdgeInsets.all(12)),
      ],
    ]);
  }

  Widget _mezcla() {
    final n = pistasParaMezcla(r).length;
    final portadas = r.topPistas.take(compacto ? 4 : 6).toList();
    final lado = compacto ? 58.0 : 92.0;
    return Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
      _Entra(t, 0, _kicker('Tu año mezclado', c1)),
      const SizedBox(height: 6),
      _Entra(t, 1, _titulo('Tus $n favoritas, sin pausas', tam: compacto ? 21 : 27)),
      const SizedBox(height: 4),
      _Entra(t, 1, _tenue('El DJ de Caudal las ordena y las une como en una pista de baile.')),
      SizedBox(height: compacto ? 10 : 22),
      _Entra(
          t,
          2,
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final p in portadas) Portada(url: '${p['miniatura'] ?? ''}', lado: lado, radio: 10),
          ])),
      if (k.interactivo) ...[
        SizedBox(height: compacto ? 10 : 22),
        _Entra(
            t,
            3,
            FilledButton.icon(
              onPressed: k.acciones.alMezclar,
              icon: const Icon(Icons.album_rounded, size: 18),
              label: const Text('Mezclar mi año', style: TextStyle(fontWeight: FontWeight.w800)),
              style: FilledButton.styleFrom(
                  backgroundColor: c1, foregroundColor: _blanco, minimumSize: const Size(0, 42), shape: const StadiumBorder()),
            )),
      ],
    ]);
  }

  Widget _cierre() {
    Widget dato(String rotulo, String valor) => Padding(
          padding: EdgeInsets.only(bottom: compacto ? 6 : 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
            SizedBox(
                width: compacto ? 100 : 112,
                child: Text(rotulo.toUpperCase(),
                    style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 1.3, color: _blanco.withValues(alpha: 0.6)))),
            Expanded(
                child: Text(valor,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: compacto ? 15 : 17, fontWeight: FontWeight.w900))),
          ]),
        );
    return Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
      _Entra(t, 0, _kicker('Tu año en resumen', c1)),
      _Entra(t, 1, _degradado('${r.anio}', _colAnio, compacto ? 56 : 84)),
      SizedBox(height: compacto ? 8 : 20),
      _Entra(
          t,
          2,
          Column(children: [
            dato('Minutos', milesAnual(r.minutos)),
            if (r.cancionTop != null) dato('Canción', r.cancionTop!.nombre),
            if (r.artistaTop != null) dato('Artista', r.artistaTop!.nombre),
            dato('Tipo', r.tipo.nombre),
            dato('Racha', '${r.rachaMasLarga} ${_plural(r.rachaMasLarga, 'día', 'días')}'),
            if (!compacto && r.estaciones.isNotEmpty) dato(r.estaciones.first.nombre, r.estaciones.first.cancion.nombre),
          ])),
      if (k.interactivo && !k.donador && k.extrasDonador > 0) ...[
        const SizedBox(height: 4),
        GestureDetector(
          onTap: k.acciones.alDonar,
          child: Text('Los donadores ven ${k.extrasDonador} capítulos más y lo pueden guardar en video.',
              style: TextStyle(
                  fontSize: 11.5,
                  color: _blanco.withValues(alpha: 0.6),
                  decoration: TextDecoration.underline,
                  decorationColor: _blanco.withValues(alpha: 0.3))),
        ),
      ],
    ]);
  }
}
