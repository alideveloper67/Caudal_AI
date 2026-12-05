import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../nucleo/audifonos.dart';
import '../../reproduccion/audifonos_control.dart';
import '../plataforma.dart';
import '../tema.dart';

/// La fila que abre «Perfil de tus audífonos» (en la hoja de Sonido; para todos).
class BotonAudifonos extends StatelessWidget {
  const BotonAudifonos({super.key, this.control});
  final ControlAudifonos? control;

  @override
  Widget build(BuildContext context) {
    final c = control ?? ControlAudifonos.i;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final m = c.modeloActual;
        return ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.headphones_rounded, color: C.texto2),
          title: const Text('Perfil de tus audífonos'),
          subtitle: Text(
              m != null && c.activo
                  ? '${m.completo} · en uso'
                  : 'Busca tu modelo y Caudal corrige cómo suena',
              style: estiloSecundario,
              maxLines: 2,
              overflow: TextOverflow.ellipsis),
          trailing: const Icon(Icons.chevron_right_rounded, color: C.texto3),
          onTap: () => AudifonosPagina.abrir(context, control: control),
        );
      },
    );
  }
}

/// «Perfil de tus audífonos»: buscar el modelo, ver su curva y comparar antes y después. Lo elegido
/// se recuerda para esa salida (cada Bluetooth por su nombre, y los de cable) y se pone solo.
class AudifonosPagina extends StatefulWidget {
  const AudifonosPagina({super.key, this.control});

  /// Para pruebas: otro control en vez del de la app.
  final ControlAudifonos? control;

  static Future<void> abrir(BuildContext context, {ControlAudifonos? control}) => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => AudifonosPagina(control: control)));

  @override
  State<AudifonosPagina> createState() => _AudifonosPaginaState();
}

class _AudifonosPaginaState extends State<AudifonosPagina> {
  final _campo = TextEditingController();
  String _busqueda = '';

  ControlAudifonos get _c => widget.control ?? ControlAudifonos.i;

  @override
  void dispose() {
    // al salir siempre vuelve a sonar con el perfil (el «Antes» es solo para comparar)
    _c.comparar(false);
    _campo.dispose();
    super.dispose();
  }

  static IconData _icono(SalidaAudifonos? s) =>
      s == null ? Icons.speaker_rounded : (s.bluetooth ? Icons.bluetooth_audio_rounded : Icons.headphones_rounded);

  Widget _titulo(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.xl, Esp.lado, Esp.s),
        child: Text(t, style: estiloTituloSeccion),
      );

  Future<void> _elegir(ModeloAudifono? m) async {
    Haptico.seleccion();
    FocusScope.of(context).unfocus();
    await _c.elegir(m);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Perfil de tus audífonos')),
      body: ListenableBuilder(
        listenable: _c,
        builder: (context, _) {
          final c = _c;
          final m = c.modeloActual;
          final sugerido = c.sugerido;
          final salida = c.salidaParaElegir;
          final resultados = buscarAudifonos(_busqueda);
          final recordados = c.recordados;
          return ListView(padding: const EdgeInsets.only(bottom: 40), children: [
            // ---- por dónde suena y qué perfil lleva
            Padding(
              padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.s, Esp.lado, 0),
              child: _TarjetaAhora(
                icono: _icono(c.salida),
                titulo: !c.puedeElegir
                    ? 'Suena por la bocina del teléfono'
                    : (c.detecta ? 'Suena por: ${salida.nombre}' : 'Perfil para este equipo'),
                texto: !c.puedeElegir
                    ? 'Conecta tus audífonos (por cable o Bluetooth) y elige aquí su modelo. La bocina del teléfono no se corrige.'
                    : m == null
                        ? 'Sin perfil. Busca tu modelo abajo y Caudal corregirá su sonido.'
                        : (c.activo ? 'Corregido como ${m.completo}' : 'Tienes ${m.completo}, pero la corrección está apagada'),
                resaltado: m != null && c.activo,
              ),
            ),

            // ---- lo que parece estar conectado
            if (sugerido != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.m, Esp.lado, 0),
                child: _Sugerencia(modelo: sugerido, alUsar: () => _elegir(sugerido)),
              ),

            // ---- la curva y el antes/después
            if (m != null) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.l, Esp.lado, 0),
                child: _TarjetaCurva(control: c, modelo: m),
              ),
              SwitchListTile.adaptive(
                title: const Text('Corregir el sonido de estos audífonos'),
                subtitle: const Text('Se suma a tu ecualizador: primero se corrige el audífono y luego va tu gusto',
                    style: estiloSecundario),
                value: c.activo,
                onChanged: (v) {
                  Haptico.seleccion();
                  c.ponerActivo(v);
                },
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Esp.lado),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => _elegir(null),
                    icon: const Icon(Icons.close_rounded, size: 18),
                    label: const Text('Quitar el perfil de esta salida'),
                    style: TextButton.styleFrom(foregroundColor: C.texto2),
                  ),
                ),
              ),
            ],

            // ---- buscar el modelo
            if (c.puedeElegir) ...[
              _titulo(m == null ? 'Busca tu modelo' : 'Cambiar de modelo'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Esp.lado),
                child: TextField(
                  key: const Key('buscar_audifonos'),
                  controller: _campo,
                  onChanged: (t) => setState(() => _busqueda = t),
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Ej.: AirPods Pro, Buds2, Tune 510, XM4…',
                    prefixIcon: const Icon(Icons.search_rounded, color: C.texto2),
                    suffixIcon: _busqueda.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Borrar',
                            icon: const Icon(Icons.close_rounded),
                            onPressed: () => setState(() {
                              _campo.clear();
                              _busqueda = '';
                            }),
                          ),
                  ),
                ),
              ),
              const SizedBox(height: Esp.s),
              if (resultados.isEmpty)
                const Padding(
                  padding: EdgeInsets.fromLTRB(Esp.lado, Esp.m, Esp.lado, 0),
                  child: Text(
                      'No está en la lista. Prueba con otra palabra o elige uno «genérico» del mismo tipo (escribe «genéricos»).',
                      style: estiloSecundario),
                ),
              for (final r in resultados)
                _FilaModelo(modelo: r, elegido: m?.id == r.id, alTocar: () => _elegir(r)),
            ],

            // ---- lo recordado
            if (recordados.isNotEmpty) ...[
              _titulo('Tus audífonos'),
              for (final r in recordados)
                ListTile(
                  leading: Icon(r.clave.startsWith('bt:') ? Icons.bluetooth_rounded : Icons.headphones_rounded,
                      color: r.clave == salida.clave ? C.acento : C.texto2),
                  title: Text(r.nombre.isEmpty ? r.modelo.completo : r.nombre, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(r.modelo.completo, style: estiloSecundario, maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: IconButton(
                    tooltip: 'Olvidar',
                    icon: const Icon(Icons.delete_outline_rounded, color: C.texto2),
                    onPressed: () => c.olvidar(r.clave),
                  ),
                ),
            ],

            Padding(
              padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.xl, Esp.lado, 0),
              child: Text(
                  'Las curvas son aproximadas: salen de cómo suele sonar cada tipo de audífono (de botón, con '
                  'gomitas, de diadema, bocina…), no de una medición de tu modelo exacto. Por eso corrigen con '
                  'suavidad. Caudal recuerda el modelo de cada audífono y lo pone solo cuando suena por él.',
                  style: estiloSecundario.copyWith(color: C.texto3)),
            ),
          ]);
        },
      ),
    );
  }
}

class _TarjetaAhora extends StatelessWidget {
  const _TarjetaAhora({required this.icono, required this.titulo, required this.texto, required this.resaltado});
  final IconData icono;
  final String titulo;
  final String texto;
  final bool resaltado;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          color: C.superficie,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: resaltado ? C.acento.withValues(alpha: 0.5) : C.borde),
        ),
        child: Padding(
          padding: const EdgeInsets.all(Esp.l),
          child: Row(children: [
            Icon(icono, color: resaltado ? C.acento : C.texto2),
            const SizedBox(width: Esp.m),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(titulo,
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                Text(texto, style: estiloSecundario),
              ]),
            ),
          ]),
        ),
      );
}

class _Sugerencia extends StatelessWidget {
  const _Sugerencia({required this.modelo, required this.alUsar});
  final ModeloAudifono modelo;
  final VoidCallback alUsar;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(Esp.l, Esp.m, Esp.s, Esp.m),
        decoration: BoxDecoration(
          color: C.acento.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(children: [
          Icon(Icons.auto_awesome_rounded, color: C.acento),
          const SizedBox(width: Esp.m),
          Expanded(
            child: Text('¿Son unos ${modelo.completo}?',
                style: const TextStyle(fontWeight: FontWeight.w700), maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
          FilledButton(
            onPressed: alUsar,
            style: FilledButton.styleFrom(
                backgroundColor: C.acento, foregroundColor: C.acentoTexto, shape: const StadiumBorder()),
            child: const Text('Usar su perfil'),
          ),
        ]),
      );
}

class _FilaModelo extends StatelessWidget {
  const _FilaModelo({required this.modelo, required this.elegido, required this.alTocar});
  final ModeloAudifono modelo;
  final bool elegido;
  final VoidCallback alTocar;

  @override
  Widget build(BuildContext context) => ListTile(
        selected: elegido,
        selectedColor: C.acento,
        leading: CircleAvatar(
          radius: 18,
          backgroundColor: elegido ? C.acento : C.superficie3,
          child: Text(
            (modelo.marca.isEmpty ? '•' : modelo.marca.characters.first).toUpperCase(),
            style: TextStyle(fontWeight: FontWeight.w800, color: elegido ? C.acentoTexto : C.texto),
          ),
        ),
        title: Text(modelo.completo, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text(modelo.tipo.nombre, style: estiloSecundario, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: elegido ? Icon(Icons.check_circle_rounded, color: C.acento) : null,
        onTap: alTocar,
      );
}

/// La curva de corrección con el «Antes / Después».
class _TarjetaCurva extends StatelessWidget {
  const _TarjetaCurva({required this.control, required this.modelo});
  final ControlAudifonos control;
  final ModeloAudifono modelo;

  @override
  Widget build(BuildContext context) {
    final antes = control.comparando || !control.activo;
    final puntos = puntosCurva(modelo.curva);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: C.superficie,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: C.borde),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Esp.l, Esp.l, Esp.l, Esp.m),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(modelo.completo, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          const SizedBox(height: 2),
          Text('${modelo.tipo.nombre} · ${modelo.tipo.detalle}', style: estiloSecundario),
          const SizedBox(height: Esp.m),
          SizedBox(
            height: 170,
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: antes ? 0 : 1),
              duration: Mov.normal,
              curve: Mov.curva,
              builder: (_, t, _) => CustomPaint(
                painter: PintorCurvaAudifono(puntos: puntos, fuerza: t, acento: C.acento),
                size: Size.infinite,
              ),
            ),
          ),
          const SizedBox(height: Esp.m),
          Center(
            child: SegmentedButton<bool>(
              key: const Key('antes_despues'),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: true, label: Text('Antes'), icon: Icon(Icons.hearing_disabled_rounded, size: 18)),
                ButtonSegment(value: false, label: Text('Después'), icon: Icon(Icons.hearing_rounded, size: 18)),
              ],
              selected: {antes},
              onSelectionChanged: !control.activo
                  ? null
                  : (s) {
                      Haptico.seleccion();
                      control.comparar(s.first);
                    },
            ),
          ),
          const SizedBox(height: Esp.s),
          Text(
              antes
                  ? 'Suena como el audífono tal cual, sin corregir.'
                  : 'Suena corregido. Cambia a «Antes» para notar la diferencia.',
              textAlign: TextAlign.center,
              style: estiloSecundario),
        ]),
      ),
    );
  }
}

/// Dibuja la curva (20 Hz a 20 kHz en escala logarítmica, ±8 dB). [fuerza] 0 = plana (antes),
/// 1 = la curva entera (después); de una a otra se anima.
class PintorCurvaAudifono extends CustomPainter {
  PintorCurvaAudifono({required this.puntos, required this.fuerza, required this.acento});
  final List<(double, double)> puntos;
  final double fuerza;
  final Color acento;

  static const _rango = 8.0;

  double _x(double hz, double ancho) => ancho * (math.log(hz / 20) / math.log(1000));
  double _y(double db, double alto) => alto / 2 - (db.clamp(-_rango, _rango) / _rango) * (alto / 2 - 8);

  @override
  void paint(Canvas canvas, Size size) {
    final ancho = size.width, alto = size.height - 14; // abajo, las frecuencias
    final rejilla = Paint()
      ..color = C.texto3.withValues(alpha: 0.25)
      ..strokeWidth = 1;
    final textos = TextStyle(fontSize: 10, color: C.texto3.withValues(alpha: 0.9));
    void etiqueta(String t, Offset o, {bool centrada = true}) {
      final tp = TextPainter(text: TextSpan(text: t, style: textos), textDirection: TextDirection.ltr)..layout();
      tp.paint(canvas, centrada ? o - Offset(tp.width / 2, 0) : o);
    }

    for (final db in [-_rango / 2, _rango / 2]) {
      canvas.drawLine(Offset(0, _y(db, alto)), Offset(ancho, _y(db, alto)), rejilla);
    }
    for (final (hz, t) in [(100.0, '100'), (1000.0, '1k'), (10000.0, '10k')]) {
      final x = _x(hz, ancho);
      canvas.drawLine(Offset(x, 0), Offset(x, alto), rejilla);
      etiqueta(t, Offset(x, alto + 2));
    }
    etiqueta('+${(_rango / 2).round()} dB', Offset(2, _y(_rango / 2, alto) - 13), centrada: false);
    etiqueta('−${(_rango / 2).round()} dB', Offset(2, _y(-_rango / 2, alto) + 1), centrada: false);
    // la línea plana (como suena sin corregir)
    canvas.drawLine(
        Offset(0, _y(0, alto)),
        Offset(ancho, _y(0, alto)),
        Paint()
          ..color = C.texto2.withValues(alpha: 0.55)
          ..strokeWidth = 1.4);
    if (puntos.isEmpty) return;

    final linea = Path(), relleno = Path()..moveTo(0, _y(0, alto));
    for (var i = 0; i < puntos.length; i++) {
      final (hz, db) = puntos[i];
      final o = Offset(_x(hz, ancho), _y(db * fuerza, alto));
      i == 0 ? linea.moveTo(o.dx, o.dy) : linea.lineTo(o.dx, o.dy);
      relleno.lineTo(o.dx, o.dy);
    }
    relleno
      ..lineTo(ancho, _y(0, alto))
      ..close();
    canvas.drawPath(
        relleno,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [acento.withValues(alpha: 0.28 * fuerza), acento.withValues(alpha: 0.04 * fuerza)],
          ).createShader(Rect.fromLTWH(0, 0, ancho, alto)));
    canvas.drawPath(
        linea,
        Paint()
          ..color = Color.lerp(C.texto2, acento, fuerza)!
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round);
  }

  @override
  bool shouldRepaint(PintorCurvaAudifono o) => o.fuerza != fuerza || o.puntos != puntos || o.acento != acento;
}
