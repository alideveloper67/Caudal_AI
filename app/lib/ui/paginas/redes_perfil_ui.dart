import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../nucleo/redes_perfil.dart';
import '../tema.dart';

/// Redes sociales del perfil (supabase/redes_perfil.sql): la fila de íconos del perfil público y el
/// editor de «Editar perfil». Íconos sobrios dibujados aquí (monocromos, del color del texto secundario):
/// la app no trae un paquete de logos de marcas.

// ============================================================ íconos

/// Un ícono sencillo de la red, de un solo color.
class IconoRed extends StatelessWidget {
  const IconoRed(this.red, {super.key, this.lado = 20, this.color});
  final RedSocial red;
  final double lado;
  final Color? color;

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size.square(lado),
        painter: _PintorRed(red, color ?? C.texto2),
      );
}

class _PintorRed extends CustomPainter {
  _PintorRed(this.red, this.color);
  final RedSocial red;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    // todo se dibuja en una caja de 24×24 y se escala
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    Paint trazo([double ancho = 1.8]) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = ancho
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    final relleno = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    switch (red) {
      case RedSocial.instagram:
        canvas.drawRRect(RRect.fromLTRBR(3.5, 3.5, 20.5, 20.5, const Radius.circular(5.5)), trazo());
        canvas.drawCircle(const Offset(12, 12), 4, trazo());
        canvas.drawCircle(const Offset(16.9, 7.1), 1.1, relleno);
      case RedSocial.tiktok:
        canvas.drawCircle(const Offset(9, 15.6), 3.6, trazo());
        canvas.drawPath(
            Path()
              ..moveTo(12.6, 15.6)
              ..lineTo(12.6, 3.6)
              ..quadraticBezierTo(13.6, 8, 18.4, 8.4),
            trazo());
      case RedSocial.x:
        canvas.drawLine(const Offset(5, 4.5), const Offset(19, 19.5), trazo(2.2));
        canvas.drawLine(const Offset(18.8, 4.5), const Offset(13.4, 10.4), trazo(1.6));
        canvas.drawLine(const Offset(10.6, 13.6), const Offset(5.2, 19.5), trazo(1.6));
      case RedSocial.facebook:
        canvas.drawCircle(const Offset(12, 12), 8.8, trazo());
        canvas.drawPath(
            Path()
              ..moveTo(12.8, 20.6)
              ..lineTo(12.8, 10.6)
              ..quadraticBezierTo(12.8, 7.6, 16, 7.6),
            trazo());
        canvas.drawLine(const Offset(10, 12.8), const Offset(15.6, 12.8), trazo());
      case RedSocial.youtube:
        canvas.drawRRect(RRect.fromLTRBR(2.5, 5.5, 21.5, 18.5, const Radius.circular(4.5)), trazo());
        canvas.drawPath(
            Path()
              ..moveTo(10, 9)
              ..lineTo(15.4, 12)
              ..lineTo(10, 15)
              ..close(),
            relleno);
      case RedSocial.spotify:
        canvas.drawCircle(const Offset(12, 12), 8.8, trazo());
        canvas.drawPath(Path()..moveTo(7.2, 9.6)..quadraticBezierTo(12, 8, 16.8, 10.2), trazo(1.7));
        canvas.drawPath(Path()..moveTo(7.8, 12.6)..quadraticBezierTo(12, 11.4, 16, 13.2), trazo(1.5));
        canvas.drawPath(Path()..moveTo(8.4, 15.4)..quadraticBezierTo(11.8, 14.6, 15.2, 16), trazo(1.3));
      case RedSocial.soundcloud:
        final nube = Path.combine(
          PathOperation.union,
          Path.combine(
            PathOperation.union,
            Path()..addOval(Rect.fromCircle(center: const Offset(14.6, 12.6), radius: 4.4)),
            Path()..addOval(Rect.fromCircle(center: const Offset(19.2, 14.4), radius: 2.6)),
          ),
          Path()..addRect(const Rect.fromLTRB(10.6, 13.2, 19.2, 17)),
        );
        canvas.drawPath(nube, trazo(1.6));
        canvas.drawLine(const Offset(3, 14), const Offset(3, 17), trazo(1.5));
        canvas.drawLine(const Offset(5.6, 12), const Offset(5.6, 17), trazo(1.5));
        canvas.drawLine(const Offset(8.2, 10.4), const Offset(8.2, 17), trazo(1.5));
      case RedSocial.web:
        canvas.drawCircle(const Offset(12, 12), 8.8, trazo());
        canvas.drawOval(Rect.fromCenter(center: const Offset(12, 12), width: 8, height: 17.6), trazo(1.5));
        canvas.drawLine(const Offset(3.4, 12), const Offset(20.6, 12), trazo(1.5));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PintorRed old) => old.red != red || old.color != color;
}

// ============================================================ el perfil

/// Abre el enlace AFUERA (la app de la red o el navegador). Solo enlaces que pasan la normalización.
Future<void> abrirRed(BuildContext context, RedPerfil r) async {
  final limpia = RedesPerfil.probar(r.red, r.url);
  final uri = limpia == null ? null : Uri.tryParse(limpia);
  var abierto = false;
  if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
    try {
      abierto = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      abierto = false;
    }
  }
  if (!abierto && context.mounted) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('No se pudo abrir ${r.red == RedSocial.web ? 'la web' : r.red.nombre}.')));
  }
}

/// Un ícono que se toca para abrir la red.
class BotonRed extends StatelessWidget {
  const BotonRed(this.red, {super.key});
  final RedPerfil red;

  @override
  Widget build(BuildContext context) {
    final etiqueta = red.red == RedSocial.web ? 'Web: ${red.visible}' : '${red.red.nombre}: ${red.visible}';
    return Semantics(
      button: true,
      link: true,
      label: 'Abrir $etiqueta',
      excludeSemantics: true,
      child: Tooltip(
        message: etiqueta,
        excludeFromSemantics: true,
        child: InkResponse(
          onTap: () => unawaited(abrirRed(context, red)),
          radius: 22,
          child: SizedBox(
            width: 40,
            height: 40,
            child: Center(child: IconoRed(red.red)),
          ),
        ),
      ),
    );
  }
}

/// La fila de íconos del perfil. Sin redes no ocupa nada.
class FilaRedesPerfil extends StatelessWidget {
  const FilaRedesPerfil({super.key, required this.redes});
  final List<RedPerfil> redes;

  @override
  Widget build(BuildContext context) {
    if (redes.isEmpty) return const SizedBox.shrink();
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 2,
      runSpacing: 0,
      children: [for (final r in redes.take(RedesPerfil.maximo)) BotonRed(r)],
    );
  }
}

/// Pide las redes de [usuario] y enseña la fila. Si no se pueden ver (perfil privado, bloqueo, menor
/// para extraños) o el servidor aún no las tiene, no enseña nada.
class RedesDePerfil extends StatefulWidget {
  const RedesDePerfil({super.key, required this.usuario, required this.api, this.arriba = 10});
  final String usuario;
  final RedesPerfilApi? api;
  final double arriba;

  @override
  State<RedesDePerfil> createState() => _RedesDePerfilState();
}

class _RedesDePerfilState extends State<RedesDePerfil> {
  List<RedPerfil> _redes = const [];

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  @override
  void didUpdateWidget(RedesDePerfil viejo) {
    super.didUpdateWidget(viejo);
    if (viejo.usuario != widget.usuario || (viejo.api == null) != (widget.api == null)) _cargar();
  }

  Future<void> _cargar() async {
    final api = widget.api;
    if (api == null || widget.usuario.trim().isEmpty) return;
    try {
      final r = await api.de(widget.usuario);
      if (mounted) setState(() => _redes = r ?? const []);
    } catch (_) {
      // sin red: el perfil se ve como siempre
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_redes.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(top: widget.arriba),
      child: FilaRedesPerfil(redes: _redes),
    );
  }
}

// ============================================================ el editor

/// Lo que se está escribiendo en «Editar perfil». Se guarda junto con el resto del perfil.
class ControlRedes extends ChangeNotifier {
  ControlRedes() {
    for (final r in RedSocial.values) {
      _campos[r] = TextEditingController()..addListener(notifyListeners);
    }
  }

  final _campos = <RedSocial, TextEditingController>{};
  final _originales = <RedSocial, String>{};
  final _abiertas = <RedSocial>{};

  TextEditingController campo(RedSocial r) => _campos[r]!;
  bool abierta(RedSocial r) => _abiertas.contains(r);

  void cargar(List<RedPerfil> redes) {
    _originales.clear();
    _abiertas.clear();
    for (final r in RedSocial.values) {
      _campos[r]!.text = '';
    }
    for (final r in redes) {
      _originales[r.red] = r.url;
      _abiertas.add(r.red);
      _campos[r.red]!.text = r.url;
    }
    notifyListeners();
  }

  void agregar(RedSocial r) {
    if (_abiertas.add(r)) notifyListeners();
  }

  void quitar(RedSocial r) {
    _abiertas.remove(r);
    _campos[r]!.text = '';
    notifyListeners();
  }

  /// Todo lo escrito (lo vacío borra la red al guardar).
  Map<RedSocial, String> get valores => {for (final r in RedSocial.values) r: _campos[r]!.text.trim()};

  bool get cambio => RedSocial.values.any((r) => _campos[r]!.text.trim() != (_originales[r] ?? ''));

  /// El error de un campo, o null si vale o está vacío.
  String? errorDe(RedSocial r) {
    try {
      RedesPerfil.normalizar(r, _campos[r]!.text);
      return null;
    } on RedNoValida catch (e) {
      return e.mensaje;
    }
  }

  /// El primer error de todo el formulario (con el nombre de la red), o null.
  String? revisar() => RedesPerfil.revisar(valores);

  @override
  void dispose() {
    for (final c in _campos.values) {
      c.dispose();
    }
    super.dispose();
  }
}

/// Los campos de las redes: los que ya tienen algo, y botones para añadir las demás.
class EditorRedesPerfil extends StatelessWidget {
  const EditorRedesPerfil({super.key, required this.control});
  final ControlRedes control;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: control,
        builder: (context, _) {
          final faltan = [for (final r in RedSocial.values) if (!control.abierta(r)) r];
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text(
              'Escribe tu @usuario o pega el enlace de tu perfil. Se ven como íconos en tu perfil, '
              'solo para quien puede verlo.',
              style: estiloSecundario,
            ),
            const SizedBox(height: Esp.m),
            for (final r in RedSocial.values)
              if (control.abierta(r)) _fila(r),
            if (faltan.isNotEmpty)
              Wrap(spacing: 6, runSpacing: 0, children: [
                for (final r in faltan)
                  ActionChip(
                    avatar: IconoRed(r, lado: 16),
                    label: Text(r.nombre),
                    tooltip: 'Añadir ${r.nombre}',
                    onPressed: () => control.agregar(r),
                  ),
              ]),
          ]);
        },
      );

  Widget _fila(RedSocial r) => Padding(
        padding: const EdgeInsets.only(bottom: Esp.m),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: TextField(
              controller: control.campo(r),
              keyboardType: TextInputType.url,
              autocorrect: false,
              enableSuggestions: false,
              maxLength: 300,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: r.nombre,
                hintText: r.pista,
                errorText: control.errorDe(r),
                errorMaxLines: 3,
                counterText: '',
                prefixIcon: Padding(padding: const EdgeInsets.all(12), child: IconoRed(r)),
                filled: true,
                fillColor: C.superficie2,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: IconButton(
              tooltip: 'Quitar ${r.nombre}',
              icon: const Icon(Icons.close_rounded, color: C.texto3),
              onPressed: () => control.quitar(r),
            ),
          ),
        ]),
      );
}
