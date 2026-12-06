// Del set grabado a una historia de 15 s: se elige el tramo del set y se abre el creador de historias
// de siempre con la canción que más se oye en ese tramo, desde el punto donde empieza a oírse. Por qué
// así (y no subir el audio del set): set_historia.dart. Parte de platos_pagina.dart.

part of 'platos_pagina.dart';

Future<void> abrirSetAHistoria(BuildContext context, SetGrabado set) => showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: C.panel,
      builder: (_) => _HojaSetHistoria(set: set),
    );

class _HojaSetHistoria extends StatefulWidget {
  const _HojaSetHistoria({required this.set});
  final SetGrabado set;

  @override
  State<_HojaSetHistoria> createState() => _HojaSetHistoriaState();
}

class _HojaSetHistoriaState extends State<_HojaSetHistoria> {
  late double _desde = tramoSugerido(widget.set);
  late List<CandidataHistoria> _candidatas = candidatasHistoria(widget.set, _desde);

  double get _maximo => max(0.0, widget.set.duracion - largoHistoria);

  void _mover(double v) => setState(() {
        _desde = v.clamp(0.0, _maximo);
        _candidatas = candidatasHistoria(widget.set, _desde);
      });

  static String _reloj(double s) {
    final t = s.round();
    return '${t ~/ 60}:${(t % 60).toString().padLeft(2, '0')}';
  }

  Future<void> _seguir(CandidataHistoria c) async {
    final api = historiasApiDe(context);
    final s = Caudal.leer(context);
    if (api == null) {
      s.avisar('Entra con tu cuenta para publicar historias.');
      return;
    }
    final nav = Navigator.of(context, rootNavigator: true);
    nav.pop();
    final llave = GlobalKey<CrearHistoriaPaginaState>();
    final futuro = nav.push<Object?>(
        MaterialPageRoute(builder: (_) => CrearHistoriaPagina(key: llave, api: api, pista: c.pistaHistoria)));
    // el creador ya existe: se le pone el tramo elegido y el texto (los dos se pueden cambiar allí)
    void ajustar(int intentos) {
      final st = llave.currentState;
      if (st == null || !st.mounted) {
        if (intentos < 30) WidgetsBinding.instance.addPostFrameCallback((_) => ajustar(intentos + 1));
        return;
      }
      st.ponerInicio(c.inicio);
      if (st.texto.text.trim().isEmpty) st.texto.text = textoHistoriaSet;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => ajustar(0));
    final h = await futuro;
    if (h != null) s.avisar('Tu historia ya está arriba: dura 24 horas.');
  }

  @override
  Widget build(BuildContext context) {
    final set = widget.set;
    final caps = capitulosDe(set);
    final elegida = elegidaHistoria(_candidatas);
    final dominante = _candidatas.isEmpty ? null : _candidatas.first;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Tu set como historia', style: estiloTituloSeccion),
          const SizedBox(height: 4),
          const Text(
              'Elige 15 s del set. La historia toca la canción que más se oye en ese tramo, desde ese punto, para que suene en el teléfono de tus amigos.',
              style: estiloSecundario),
          const SizedBox(height: 14),
          // el set entero con sus canciones y el tramo elegido
          SizedBox(
            height: 46,
            child: LayoutBuilder(builder: (context, c) {
              void tocar(double x) => _mover(x / c.maxWidth * set.duracion - largoHistoria / 2);
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => tocar(d.localPosition.dx),
                onHorizontalDragUpdate: (d) => tocar(d.localPosition.dx),
                child: CustomPaint(
                  size: Size(c.maxWidth, 46),
                  painter: _PintorTramoSet(set.duracion, [for (final k in caps) k.inicio], _desde, largoHistoria),
                ),
              );
            }),
          ),
          Slider(
            value: _desde.clamp(0.0, max(0.001, _maximo)),
            max: max(0.001, _maximo),
            onChanged: _maximo <= 0 ? null : _mover,
            semanticFormatterCallback: (v) => 'Desde ${_reloj(v)}',
          ),
          Text('Del ${_reloj(_desde)} al ${_reloj(min(set.duracion, _desde + largoHistoria))} del set',
              textAlign: TextAlign.center, style: estiloDetalle),
          const SizedBox(height: 12),
          if (elegida == null)
            Text(
                dominante == null
                    ? 'En ese tramo no se oye ninguna canción: muévelo a donde suene la mezcla.'
                    : '«${dominante.pista.titulo}» es un archivo de tu teléfono y no sonaría en otros. Elige un tramo con canciones del buscador.',
                style: const TextStyle(color: C.error, fontSize: 13))
          else ...[
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Portada(url: '${elegida.pista.pista['miniatura'] ?? ''}', lado: 48, radio: 8),
              title: Text(elegida.pista.titulo, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text('${elegida.pista.artista} · desde el ${_reloj(elegida.inicio.toDouble())} de la canción',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
            ),
            if (!identical(elegida, dominante))
              Text('La que más se oye es un archivo de tu teléfono: va «${elegida.pista.titulo}», que también suena ahí.',
                  style: estiloDetalle),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: () => _seguir(elegida),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48), shape: const StadiumBorder()),
              icon: const Icon(Icons.auto_stories_rounded),
              label: const Text('Seguir con la historia'),
            ),
          ],
          const SizedBox(height: 6),
          const Text('La historia suena con la canción original: los efectos y la otra canción quedan en tu archivo del set.',
              style: estiloDetalle),
        ]),
      ),
    );
  }
}

class _PintorTramoSet extends CustomPainter {
  _PintorTramoSet(this.duracion, this.cortes, this.desde, this.largo);
  final double duracion, desde, largo;
  final List<double> cortes;

  static const _colores = [Color(0xFF4D8BFF), Color(0xFFA36BFF), Color(0xFF2BD9D9), Color(0xFFFF8A2B), Color(0xFFFF5FC8)];

  @override
  void paint(Canvas c, Size s) {
    if (duracion <= 0) return;
    final h = s.height;
    final r = RRect.fromRectAndRadius(Rect.fromLTWH(0, 8, s.width, h - 16), const Radius.circular(6));
    c.save();
    c.clipRRect(r);
    for (var i = 0; i < cortes.length; i++) {
      final x0 = cortes[i] / duracion * s.width;
      final x1 = i + 1 < cortes.length ? cortes[i + 1] / duracion * s.width : s.width;
      c.drawRect(Rect.fromLTRB(x0, 0, x1, h), Paint()..color = _colores[i % _colores.length].withValues(alpha: 0.45));
    }
    c.restore();
    final x0 = desde / duracion * s.width, x1 = min(s.width, (desde + largo) / duracion * s.width);
    final marco = RRect.fromRectAndRadius(Rect.fromLTRB(x0, 2, max(x0 + 4, x1), h - 2), const Radius.circular(6));
    c.drawRRect(marco, Paint()..color = Colors.white.withValues(alpha: 0.18));
    c.drawRRect(marco, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..color = Colors.white);
  }

  @override
  bool shouldRepaint(_PintorTramoSet o) => o.desde != desde || o.duracion != duracion;
}
