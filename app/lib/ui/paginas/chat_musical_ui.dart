import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../../nucleo/chat.dart';
import '../../nucleo/coleccion.dart' show Json;
import '../../nucleo/dedicatorias.dart';
import '../../nucleo/escuchando_ahora.dart';
import '../../nucleo/fragmento_chat.dart';
import '../../nucleo/juntos.dart';
import '../../nucleo/letras_cache.dart';
import '../../nucleo/nube.dart';
import '../../reproduccion/reproductor.dart';
import '../comunes.dart';
import '../premium/dedicatoria_ui.dart' show controlDeReproductor;
import '../premium/elegir_cancion.dart';
import '../servicios.dart';
import '../tema.dart';
import 'juntos_pagina.dart';
import '../compatibilidad_ui.dart' show TarjetaCompatibilidad;

// Lo musical del chat: fragmentos que empiezan en el segundo exacto, «Escuchando ahora» con
// «Escuchar con…», y «Lo que los dos aman» con «Escuchar nuestra mezcla».

String _errorDe(Object e) =>
    e is ErrorNube ? e.mensaje : 'No se pudo conectar. Revisa tu internet y vuelve a probar.';

// ============================================================ fragmentos: sonar

/// El único fragmento que suena a la vez (de cualquier burbuja). [clave] dice cuál, para que su tarjeta
/// muestre que está sonando; tocar otro corta el anterior y vuelve a lo de antes.
class SonadorFragmentos {
  SonadorFragmentos._();
  static final SonadorFragmentos i = SonadorFragmentos._();

  final ValueNotifier<String?> clave = ValueNotifier(null);
  SonarFragmento? _actual;

  /// Para pruebas: cómo se construye el que suena (por defecto, con el reproductor de Caudal).
  SonarFragmento Function(Reproductor r)? fabrica;

  Future<bool> sonar(Reproductor r, String cual, Json pista, Fragmento f) async {
    final antes = _actual;
    if (antes != null && antes.enMarcha) {
      antes.terminar();
      // se espera a que el anterior devuelva lo de antes antes de empezar el nuevo
      for (var i = 0; i < 40 && antes.enMarcha; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      if (clave.value == cual) return true; // tocar el que ya sonaba = pararlo
    }
    final s = (fabrica ?? (r) => SonarFragmento(controlDeReproductor(r)))(r);
    _actual = s;
    clave.value = cual;
    try {
      return await s.sonarTramo(pista, inicio: f.inicio, duracion: Duration(seconds: f.duracion));
    } finally {
      if (identical(_actual, s)) {
        _actual = null;
        clave.value = null;
      }
    }
  }

  /// Para el que suena (vuelve a lo de antes).
  void parar() => _actual?.terminar();
}

// ============================================================ fragmentos: la tarjeta

/// El fragmento dentro de la burbuja del chat: el tramo, el verso y un botón que lo hace sonar.
class FragmentoEnChat extends StatelessWidget {
  const FragmentoEnChat({super.key, required this.pista, required this.mio, required this.clave});
  final Json pista;
  final bool mio;

  /// Qué mensaje es (para saber si es el que suena).
  final String clave;

  @override
  Widget build(BuildContext context) {
    final f = Fragmento.de(pista);
    if (f == null) return const SizedBox.shrink();
    final s = Caudal.of(context);
    final limpia = Fragmento.pistaLimpia(pista);
    final titulo = '${pista['titulo'] ?? ''}';
    final artista = '${pista['artista'] ?? ''}';
    final texto = mio ? C.acentoTexto : C.texto;
    final suave = mio ? C.acentoTexto.withValues(alpha: 0.75) : C.texto2;
    final acento = mio ? C.acentoTexto : C.acento;
    return ValueListenableBuilder<String?>(
      valueListenable: SonadorFragmentos.i.clave,
      builder: (context, sonando, _) {
        final activo = sonando == clave;
        return Semantics(
          button: true,
          label: 'Fragmento de $titulo, de ${Fragmento.tiempo(f.inicio)} a ${Fragmento.tiempo(f.fin)}. '
              '${activo ? 'Sonando. Toca para pararlo' : 'Toca para escucharlo'}',
          excludeSemantics: true,
          child: GestureDetector(
            onTap: () async {
              final ok = await SonadorFragmentos.i.sonar(s.reproductor, clave, pista, f);
              if (!ok && context.mounted && SonadorFragmentos.i.clave.value == null) {
                s.avisar('No se pudo reproducir el fragmento. Revisa tu internet.');
              }
            },
            onLongPress: () => s.hojaPista(context, limpia),
            child: SizedBox(
              width: 260,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Row(children: [
                  Stack(alignment: Alignment.center, children: [
                    Portada(url: '${pista['miniatura'] ?? ''}', lado: 54, radio: 10),
                    Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.55), shape: BoxShape.circle),
                      child: Icon(activo ? Icons.stop_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 20),
                    ),
                  ]),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(titulo, maxLines: 2, overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontWeight: FontWeight.w800, color: texto, height: 1.2)),
                      Text(artista, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.5, color: suave)),
                    ]),
                  ),
                ]),
                if (f.verso.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
                    decoration: BoxDecoration(
                      color: (mio ? Colors.black : C.acento).withValues(alpha: mio ? 0.12 : 0.1),
                      borderRadius: BorderRadius.circular(10),
                      border: Border(left: BorderSide(color: acento, width: 3)),
                    ),
                    child: Text('“${f.verso}”', maxLines: 3, overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 14, fontStyle: FontStyle.italic, color: texto, height: 1.3)),
                  ),
                ],
                const SizedBox(height: 8),
                _OndaTramo(
                  semilla: '${limpia['video_id'] ?? titulo}',
                  fragmento: f,
                  total: math.max(Fragmento.duracionCancion(pista), f.fin + 20),
                  color: acento,
                  fondo: suave.withValues(alpha: 0.35),
                  progreso: activo ? s.reproductor.posicion : null,
                ),
                const SizedBox(height: 4),
                Row(children: [
                  Icon(activo ? Icons.graphic_eq_rounded : Icons.content_cut_rounded, size: 14, color: acento),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(activo ? 'Sonando · ${f.duracion} s' : '${f.tramo} · ${f.duracion} s',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: acento,
                            fontFeatures: const [FontFeature.tabularFigures()])),
                  ),
                ]),
              ]),
            ),
          ),
        );
      },
    );
  }
}

/// La forma de onda pequeña de la tarjeta, con el tramo marcado (y lo que va sonando, si suena).
class _OndaTramo extends StatelessWidget {
  const _OndaTramo(
      {required this.semilla, required this.fragmento, required this.total, required this.color, required this.fondo,
      this.progreso});
  final String semilla;
  final Fragmento fragmento;
  final int total;
  final Color color;
  final Color fondo;
  final ValueListenable<Duration>? progreso;

  @override
  Widget build(BuildContext context) {
    Widget pintar(double avance) => CustomPaint(
          size: const Size(double.infinity, 26),
          painter: _PintorOnda(
            barras: Fragmento.formaDeOnda(semilla, 46),
            desde: fragmento.inicio / total,
            hasta: fragmento.fin / total,
            color: color,
            fondo: fondo,
            avance: avance,
          ),
        );
    final p = progreso;
    if (p == null) return pintar(0);
    return ValueListenableBuilder<Duration>(
      valueListenable: p,
      builder: (_, pos, _) =>
          pintar(((pos.inMilliseconds / 1000 - fragmento.inicio) / fragmento.duracion).clamp(0.0, 1.0)),
    );
  }
}

class _PintorOnda extends CustomPainter {
  _PintorOnda(
      {required this.barras, required this.desde, required this.hasta, required this.color, required this.fondo,
      this.avance = 0, this.brillo});
  final List<double> barras;
  final double desde;
  final double hasta;
  final Color color;
  final Color fondo;

  /// 0..1 dentro del tramo: lo que ya sonó se pinta más fuerte.
  final double avance;

  /// Si hay, un velo detrás del tramo (en el selector grande).
  final Color? brillo;

  @override
  void paint(Canvas canvas, Size size) {
    final n = barras.length;
    if (n == 0) return;
    final paso = size.width / n;
    final ancho = math.max(1.5, paso * 0.58);
    if (brillo != null) {
      final r = RRect.fromRectAndRadius(
          Rect.fromLTRB(desde * size.width, 0, math.min(size.width, hasta * size.width), size.height),
          const Radius.circular(8));
      canvas.drawRRect(r, Paint()..color = brillo!);
    }
    final pinta = Paint()..strokeCap = StrokeCap.round;
    final sonado = desde + (hasta - desde) * avance;
    for (var i = 0; i < n; i++) {
      final x = paso * (i + 0.5);
      final rel = (i + 0.5) / n;
      final dentro = rel >= desde && rel <= hasta;
      final h = math.max(3.0, barras[i] * size.height);
      pinta
        ..color = !dentro ? fondo : (avance > 0 && rel > sonado ? color.withValues(alpha: 0.5) : color)
        ..strokeWidth = ancho;
      canvas.drawLine(Offset(x, (size.height - h) / 2), Offset(x, (size.height + h) / 2), pinta);
    }
  }

  @override
  bool shouldRepaint(_PintorOnda o) =>
      o.desde != desde || o.hasta != hasta || o.avance != avance || o.color != color || o.barras != barras;
}

// ============================================================ fragmentos: elegirlo

/// «Enviar un fragmento»: la canción (la que suena o otra), dónde empieza (barra con forma de onda o
/// tocando un verso de la letra sincronizada) y cuánto dura (hasta 30 s). Devuelve la pista lista para
/// mandar por el chat, o null.
Future<Json?> hojaFragmento(BuildContext context, {required String para, Json? pista}) {
  final s = Caudal.leer(context);
  return showModalBottomSheet<Json>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: C.panel,
    showDragHandle: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (_) => HojaFragmento(para: para, pista: pista ?? s.reproductor.actual),
  );
}

class HojaFragmento extends StatefulWidget {
  const HojaFragmento({super.key, required this.para, this.pista, this.letra});
  final String para;
  final Json? pista;

  /// De dónde sale la letra (en las pruebas, una fija). Por defecto, la de [LetrasCache].
  final Future<List<(int, String)>> Function(Json pista)? letra;

  @override
  State<HojaFragmento> createState() => _HojaFragmentoState();
}

class _HojaFragmentoState extends State<HojaFragmento> {
  Json? _pista;
  int _inicio = 0;
  int _duracion = Fragmento.porDefecto;
  List<(int, String)> _lineas = const [];
  List<(int, String)> _versos = const [];
  int _desfase = 0;
  bool _buscandoLetra = false;
  int _total = 0;

  @override
  void initState() {
    super.initState();
    final p = widget.pista;
    if (Fragmento.sePuedeMandar(p)) {
      _poner(Fragmento.pistaLimpia(p!), desdeLoQueSuena: true);
    }
  }

  @override
  void dispose() {
    SonadorFragmentos.i.parar();
    super.dispose();
  }

  void _poner(Json p, {bool desdeLoQueSuena = false}) {
    final r = Caudal.leer(context).reproductor;
    final esLaQueSuena = r.actual != null && '${r.actual!['video_id'] ?? ''}' == '${p['video_id'] ?? ''}';
    _pista = p;
    _total = Fragmento.duracionCancion(p);
    if (_total <= 0 && esLaQueSuena) _total = r.duracion.value.inSeconds;
    // si es la que suena, el fragmento empieza donde la persona está escuchando
    _inicio = desdeLoQueSuena && esLaQueSuena
        ? Fragmento.ajustarInicio(math.max(0, r.posicion.value.inSeconds - 2), _duracion, _total)
        : 0;
    _lineas = const [];
    _versos = const [];
    unawaited(_cargarLetra(p));
  }

  Future<void> _cargarLetra(Json p) async {
    setState(() => _buscandoLetra = true);
    List<(int, String)> lineas = const [];
    var desfase = 0;
    try {
      final propia = widget.letra;
      if (propia != null) {
        lineas = await propia(p);
      } else {
        final l = await LetrasCache.i.obtener(p).timeout(const Duration(seconds: 10));
        lineas = lineasConTiempo(l);
        desfase = LetrasCache.i.desfase('${p['clave'] ?? ''}');
      }
    } catch (_) {}
    if (!mounted || !identical(_pista, p)) return;
    setState(() {
      _buscandoLetra = false;
      _lineas = lineas;
      _desfase = desfase;
      _versos = Fragmento.versosTocables(lineas, desfaseMs: desfase);
    });
  }

  Future<void> _elegir() async {
    final p = await elegirCancion(context, titulo: 'Fragmento para ${widget.para}');
    if (p != null && mounted) {
      if (!Fragmento.sePuedeMandar(p)) {
        Caudal.leer(context).avisar('Esa canción es un archivo del teléfono: solo se pueden mandar canciones en línea.');
        return;
      }
      SonadorFragmentos.i.parar();
      setState(() => _poner(Fragmento.pistaLimpia(p)));
    }
  }

  /// Hasta dónde llega la barra: la canción entera, o (sin saberlo) un poco más allá de lo elegido.
  int get _escala => _total > 0 ? _total : math.max(300, _inicio + _duracion + 60);

  void _fijarInicio(int segundos) {
    setState(() => _inicio = Fragmento.ajustarInicio(segundos, _duracion, _total));
  }

  Fragmento get _fragmento =>
      Fragmento(inicio: _inicio, duracion: _duracion, verso: Fragmento.versoEn(_lineas, _inicio, desfaseMs: _desfase));

  Future<void> _probar() async {
    final p = _pista;
    if (p == null) return;
    final s = Caudal.leer(context);
    final ok = await SonadorFragmentos.i.sonar(s.reproductor, 'prueba', p, _fragmento);
    if (!ok && mounted && SonadorFragmentos.i.clave.value == null) {
      s.avisar('No se pudo reproducir el fragmento. Revisa tu internet.');
    }
  }

  void _enviar() {
    final p = _pista;
    if (p == null) return;
    SonadorFragmentos.i.parar();
    Navigator.of(context).pop(Fragmento.conFragmento(p, _fragmento));
  }

  @override
  Widget build(BuildContext context) {
    final p = _pista;
    final f = _fragmento;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(Esp.lado, 0, Esp.lado, Esp.xl),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text('Un fragmento para ${widget.para}',
            maxLines: 2, overflow: TextOverflow.ellipsis, style: estiloTituloSeccion.copyWith(fontSize: 20)),
        const SizedBox(height: 4),
        const Text('Elige desde qué segundo empieza (por ejemplo, el coro) y cuánto dura.', style: estiloSecundario),
        const SizedBox(height: Esp.l),
        if (p == null)
          Container(
            padding: const EdgeInsets.all(Esp.xl),
            decoration: BoxDecoration(color: C.superficie, borderRadius: BorderRadius.circular(18), border: Border.all(color: C.borde)),
            child: const Text('Elige una canción para cortar su mejor parte.', textAlign: TextAlign.center, style: estiloSecundario),
          )
        else
          Row(children: [
            Portada(url: '${p['miniatura'] ?? ''}', lado: 56, radio: 12),
            const SizedBox(width: Esp.m),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${p['titulo'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5)),
                Text('${p['artista'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
              ]),
            ),
          ]),
        const SizedBox(height: Esp.s),
        OutlinedButton.icon(
          onPressed: _elegir,
          icon: const Icon(Icons.library_music_rounded, size: 18),
          label: Text(p == null ? 'Elegir la canción' : 'Cambiar la canción'),
        ),
        if (p != null) ...[
          const SizedBox(height: Esp.l),
          Row(children: [
            const Expanded(child: Text('Empieza en', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5))),
            IconButton(
              tooltip: 'Un segundo antes',
              visualDensity: VisualDensity.compact,
              onPressed: _inicio > 0 ? () => _fijarInicio(_inicio - 1) : null,
              icon: const Icon(Icons.remove_rounded),
            ),
            Text(Fragmento.tiempo(_inicio),
                style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: C.acento,
                    fontFeatures: const [FontFeature.tabularFigures()])),
            IconButton(
              tooltip: 'Un segundo después',
              visualDensity: VisualDensity.compact,
              onPressed: () => _fijarInicio(_inicio + 1),
              icon: const Icon(Icons.add_rounded),
            ),
          ]),
          SelectorTramo(
            semilla: '${p['video_id'] ?? ''}',
            inicio: _inicio,
            duracion: _duracion,
            escala: _escala,
            alCambiar: _fijarInicio,
          ),
          const SizedBox(height: 2),
          Row(children: [
            Text('0:00', style: estiloDetalle),
            const Spacer(),
            Text(_total > 0 ? Fragmento.tiempo(_total) : '', style: estiloDetalle),
          ]),
          const SizedBox(height: Esp.m),
          const Text('Dura', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
          const SizedBox(height: Esp.s),
          Wrap(spacing: Esp.s, children: [
            for (final d in Fragmento.duraciones)
              ChoiceChip(
                label: Text('$d s'),
                selected: _duracion == d,
                onSelected: (_) => setState(() {
                  _duracion = d;
                  _inicio = Fragmento.ajustarInicio(_inicio, d, _total);
                }),
              ),
          ]),
          const SizedBox(height: Esp.l),
          if (_versos.isNotEmpty) ...[
            const Text('O toca un verso para empezar ahí',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
            const SizedBox(height: Esp.s),
            _Versos(versos: _versos, actual: f.verso, inicio: _inicio, alElegir: _fijarInicio),
            const SizedBox(height: Esp.l),
          ] else if (_buscandoLetra)
            const Padding(
              padding: EdgeInsets.only(bottom: Esp.l),
              child: Row(children: [
                SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                SizedBox(width: 8),
                Text('Buscando la letra…', style: estiloDetalle),
              ]),
            ),
          if (f.verso.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(bottom: Esp.l),
              padding: const EdgeInsets.all(Esp.m),
              decoration: BoxDecoration(
                color: C.superficie,
                borderRadius: BorderRadius.circular(14),
                border: Border(left: BorderSide(color: C.acento, width: 3)),
              ),
              child: Text('“${f.verso}”', style: const TextStyle(fontStyle: FontStyle.italic, fontSize: 15, height: 1.35)),
            ),
          ValueListenableBuilder<String?>(
            valueListenable: SonadorFragmentos.i.clave,
            builder: (_, sonando, _) => OutlinedButton.icon(
              onPressed: _probar,
              icon: Icon(sonando == 'prueba' ? Icons.stop_rounded : Icons.headphones_rounded, size: 18),
              label: Text(sonando == 'prueba' ? 'Parar' : 'Escuchar el tramo'),
            ),
          ),
          const SizedBox(height: Esp.s),
          FilledButton.icon(
            onPressed: _enviar,
            icon: const Icon(Icons.send_rounded, size: 18),
            label: Text('Enviar ${f.tramo}'),
          ),
        ],
      ]),
    );
  }
}

/// La barra grande con forma de onda: se toca o se arrastra para elegir dónde empieza el tramo.
class SelectorTramo extends StatelessWidget {
  const SelectorTramo(
      {super.key, required this.semilla, required this.inicio, required this.duracion, required this.escala,
      required this.alCambiar});
  final String semilla;
  final int inicio;
  final int duracion;

  /// Los segundos que abarca la barra entera.
  final int escala;
  final ValueChanged<int> alCambiar;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final ancho = c.maxWidth;
      // se arrastra el tramo por su centro: queda bajo el dedo
      void mover(double x) {
        final centro = (x / ancho).clamp(0.0, 1.0) * escala;
        alCambiar((centro - duracion / 2).round());
      }

      return Semantics(
        slider: true,
        label: 'Dónde empieza el fragmento',
        value: Fragmento.tiempo(inicio),
        increasedValue: Fragmento.tiempo(inicio + 5),
        decreasedValue: Fragmento.tiempo(math.max(0, inicio - 5)),
        onIncrease: () => alCambiar(inicio + 5),
        onDecrease: () => alCambiar(inicio - 5),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => mover(d.localPosition.dx),
          onHorizontalDragUpdate: (d) => mover(d.localPosition.dx),
          child: Container(
            height: 76,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
            decoration: BoxDecoration(color: C.superficie, borderRadius: BorderRadius.circular(16), border: Border.all(color: C.borde)),
            child: CustomPaint(
              size: Size.infinite,
              painter: _PintorOnda(
                barras: Fragmento.formaDeOnda(semilla, math.max(40, (ancho / 6).round())),
                desde: inicio / escala,
                hasta: (inicio + duracion) / escala,
                color: C.acento,
                fondo: C.texto3.withValues(alpha: 0.45),
                brillo: C.acento.withValues(alpha: 0.14),
              ),
            ),
          ),
        ),
      );
    });
  }
}

/// La letra sincronizada como lista de versos que se tocan para fijar el inicio.
class _Versos extends StatelessWidget {
  const _Versos({required this.versos, required this.actual, required this.inicio, required this.alElegir});
  final List<(int, String)> versos;
  final String actual;
  final int inicio;
  final ValueChanged<int> alElegir;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxHeight: 220),
      decoration: BoxDecoration(color: C.superficie, borderRadius: BorderRadius.circular(16), border: Border.all(color: C.borde)),
      child: ListView.builder(
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(vertical: 6),
        itemCount: versos.length,
        itemBuilder: (_, i) {
          final (seg, texto) = versos[i];
          final elegido = seg == inicio || (texto == actual && (i + 1 >= versos.length || versos[i + 1].$1 > inicio) && seg <= inicio);
          return InkWell(
            onTap: () => alElegir(seg),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Esp.m, vertical: 8),
              child: Row(children: [
                SizedBox(
                  width: 44,
                  child: Text(Fragmento.tiempo(seg),
                      style: TextStyle(fontSize: 12, color: elegido ? C.acento : C.texto3,
                          fontFeatures: const [FontFeature.tabularFigures()])),
                ),
                Expanded(
                  child: Text(texto,
                      style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: elegido ? FontWeight.w800 : FontWeight.w500,
                          color: elegido ? C.texto : C.texto2)),
                ),
                if (elegido) Icon(Icons.play_arrow_rounded, size: 18, color: C.acento),
              ]),
            ),
          );
        },
      ),
    );
  }
}

// ============================================================ escuchando ahora

/// Lo que suenan los amigos ahora (de la nube, como mucho una vez cada 45 s).
class EscuchandoAmigos extends ValueNotifier<Map<String, Escuchando>> {
  EscuchandoAmigos._() : super(const {});
  static final EscuchandoAmigos i = EscuchandoAmigos._();

  DateTime? _ultima;
  bool _pidiendo = false;

  Future<void> refrescar(Sesion? sesion, {bool forzar = false}) async {
    if (sesion == null || sesion.acceso.isEmpty || _pidiendo) return;
    final ahora = DateTime.now();
    if (!forzar && _ultima != null && ahora.difference(_ultima!) < const Duration(seconds: 45)) return;
    _pidiendo = true;
    _ultima = ahora;
    try {
      value = await ApiEscuchando(sesion).amigos();
    } catch (_) {
      // sin red o con una base sin chat_musical.sql: simplemente no se muestra
    } finally {
      _pidiendo = false;
    }
  }

  /// Lo de esa persona si sigue vigente (10 minutos como mucho, por si la lista quedó vieja).
  Escuchando? de(String id) {
    final e = value[id];
    if (e == null || DateTime.now().difference(e.actualizado) > const Duration(minutes: 10)) return null;
    return e;
  }
}

/// La línea «🎧 Título · Artista» bajo el nombre, en la lista de chats.
class LineaEscuchando extends StatelessWidget {
  const LineaEscuchando({super.key, required this.e});
  final Escuchando e;

  @override
  Widget build(BuildContext context) => Semantics(
        label: '${e.visible} está escuchando ${e.cancion}',
        excludeSemantics: true,
        child: Row(children: [
          BarrasSonando(color: C.acento, alto: 11),
          const SizedBox(width: 6),
          Flexible(
            child: Text(e.cancion,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: C.acento)),
          ),
        ]),
      );
}

/// La franja bajo la cabecera de la conversación: qué suena tu amigo y «Escuchar con…».
class BarraEscuchando extends StatelessWidget {
  const BarraEscuchando({super.key, required this.e, required this.alEscucharCon});
  final Escuchando e;
  final VoidCallback alEscucharCon;

  @override
  Widget build(BuildContext context) {
    final s = Caudal.of(context);
    final estrecho = MediaQuery.sizeOf(context).width < 380;
    return Material(
      color: C.panel,
      child: InkWell(
        onTap: () => s.hojaPista(context, e.pista),
        child: Container(
          padding: const EdgeInsets.fromLTRB(Esp.lado, 8, Esp.s, 8),
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: [C.acento.withValues(alpha: 0.16), C.panel]),
            border: Border(bottom: BorderSide(color: C.borde)),
          ),
          child: Row(children: [
            Stack(alignment: Alignment.bottomRight, children: [
              Portada(url: '${e.pista['miniatura'] ?? ''}', lado: 40, radio: 8),
              Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(color: C.panel, borderRadius: BorderRadius.circular(6)),
                child: BarrasSonando(color: C.acento, alto: 10),
              ),
            ]),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${e.visible} está escuchando', maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloDetalle),
                Text(e.cancion, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
              ]),
            ),
            const SizedBox(width: 6),
            estrecho
                ? IconButton.filledTonal(
                    tooltip: 'Escuchar con ${e.visible}',
                    onPressed: alEscucharCon,
                    icon: const Icon(Icons.headphones_rounded),
                  )
                : FilledButton.tonalIcon(
                    onPressed: alEscucharCon,
                    icon: const Icon(Icons.headphones_rounded, size: 18),
                    label: Text('Escuchar con ${_corto(e.visible)}'),
                  ),
          ]),
        ),
      ),
    );
  }

  static String _corto(String n) {
    final primero = n.trim().split(RegExp(r'\s+')).first;
    return primero.length > 12 ? '${primero.substring(0, 11)}…' : primero;
  }
}

/// «Escuchar con…»: si tu amigo ya está en una sala de «Escuchar juntos», te unes; si no, se crea una
/// con lo que está escuchando y se le manda la invitación por el chat. [mandar] envía un texto al chat.
Future<void> escucharCon(BuildContext context, Escuchando e, {required Future<void> Function(String texto) mandar}) async {
  final s = Caudal.leer(context);
  final activa = SalaJuntos.activa.value;
  final nav = Navigator.of(context);
  void abrirSala() => nav.push(MaterialPageRoute<void>(builder: (_) => const JuntosPagina()));
  if (activa != null && e.sala != null && activa.codigo == e.sala) {
    abrirSala();
    return;
  }
  final unirse = e.sala != null;
  final si = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('Escuchar con ${e.visible}'),
      content: Text(unirse
          ? '${e.visible} está en una sala de «Escuchar juntos». Entrarás y oirán lo mismo a la vez.'
          : 'Empezará a sonar «${e.titulo}» en una sala de «Escuchar juntos» y le mandaremos la invitación '
              'por este chat. Cuando entre, oirán lo mismo a la vez.'
              '${activa != null ? '\n\nSaldrás de la sala en la que estás.' : ''}'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
        FilledButton.icon(
          onPressed: () => Navigator.pop(c, true),
          icon: const Icon(Icons.headphones_rounded, size: 18),
          label: Text(unirse ? 'Entrar' : 'Invitar y escuchar'),
        ),
      ],
    ),
  );
  if (si != true) return;
  s.avisar(unirse ? 'Entrando en la sala…' : 'Preparando la sala…');
  try {
    await activa?.salir();
    final control = ControlReproductor(s.reproductor);
    final SalaJuntos sala;
    if (unirse) {
      sala = await SalaJuntos.unirse(e.sala!, control: control, nombre: s.cuenta.nombre, usuario: s.cuenta.usuario);
    } else {
      sala = await SalaJuntos.crear(control: control, nombre: s.cuenta.nombre, usuario: s.cuenta.usuario);
      // como anfitrión, lo que suena aquí es lo que suena en la sala
      await s.reproductor.reproducirPista(e.pista, conRadio: true);
      await mandar(InvitacionJuntos.texto(sala.codigo, titulo: e.titulo));
    }
    SalaJuntos.activa.value = sala;
    abrirSala();
  } on ErrorJuntos catch (x) {
    s.avisar(x.mensaje);
  } catch (x) {
    s.avisar(x is ErrorNube ? x.mensaje : 'No se pudo abrir la sala. Revisa tu conexión a internet.');
  }
}

/// La invitación a «Escuchar juntos» dentro de la burbuja: con «Unirme» (o «Abrir la sala» si es tuya).
class InvitacionEnChat extends StatelessWidget {
  const InvitacionEnChat({super.key, required this.invitacion, required this.mio, required this.otro});
  final InvitacionJuntos invitacion;
  final bool mio;
  final String otro;

  @override
  Widget build(BuildContext context) {
    final texto = mio ? C.acentoTexto : C.texto;
    final suave = mio ? C.acentoTexto.withValues(alpha: 0.75) : C.texto2;
    return SizedBox(
      width: 250,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: (mio ? C.acentoTexto : C.acento).withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(Icons.headphones_rounded, color: mio ? C.acentoTexto : C.acento),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(mio ? 'Invitaste a $otro' : '$otro te invita a escuchar juntos',
                  maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w800, color: texto, height: 1.2)),
              Text(invitacion.titulo.isEmpty ? 'Sala ${invitacion.codigo}' : '«${invitacion.titulo}» · Sala ${invitacion.codigo}',
                  maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: suave)),
            ]),
          ),
        ]),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: mio ? C.acentoTexto : C.acento,
              foregroundColor: mio ? C.acento : C.acentoTexto,
              visualDensity: VisualDensity.compact,
            ),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => JuntosPagina(
                    codigoInicial: SalaJuntos.activa.value?.codigo == invitacion.codigo ? null : invitacion.codigo))),
            icon: const Icon(Icons.login_rounded, size: 18),
            label: Text(mio || SalaJuntos.activa.value?.codigo == invitacion.codigo ? 'Abrir la sala' : 'Unirme'),
          ),
        ),
      ]),
    );
  }
}

/// Tres barritas que laten (quietas con «Quitar animaciones»).
class BarrasSonando extends StatefulWidget {
  const BarrasSonando({super.key, required this.color, this.alto = 14});
  final Color color;
  final double alto;

  @override
  State<BarrasSonando> createState() => _BarrasSonandoState();
}

class _BarrasSonandoState extends State<BarrasSonando> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) == true) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.alto;
    return ExcludeSemantics(
      child: SizedBox(
        width: a * 0.95,
        height: a,
        child: AnimatedBuilder(
          animation: _c,
          builder: (_, _) => Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < 3; i++)
                Container(
                  width: a * 0.22,
                  height: a * (0.35 + 0.65 * (0.5 + 0.5 * math.sin((_c.value + i * 0.29) * 2 * math.pi))),
                  decoration: BoxDecoration(color: widget.color, borderRadius: BorderRadius.circular(2)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// «Mostrar lo que escucho» (en la privacidad de «Editar perfil»): tus amigos ven qué suena.
class InterruptorMostrarEscuchando extends StatefulWidget {
  const InterruptorMostrarEscuchando({super.key});

  @override
  State<InterruptorMostrarEscuchando> createState() => _InterruptorMostrarEscuchandoState();
}

class _InterruptorMostrarEscuchandoState extends State<InterruptorMostrarEscuchando> {
  bool? _valor;
  bool _ocupado = false;
  ApiEscuchando? _api;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _cargar());
  }

  Future<void> _cargar() async {
    final sesion = Caudal.leer(context).cuenta.sesion;
    if (sesion == null || sesion.acceso.isEmpty) return;
    _api = ApiEscuchando(sesion);
    try {
      final v = await _api!.ajuste();
      if (mounted) setState(() => _valor = v);
    } catch (_) {
      // una base sin chat_musical.sql: el interruptor no aparece
    }
  }

  Future<void> _cambiar(bool v) async {
    final api = _api;
    if (api == null || _ocupado) return;
    setState(() {
      _ocupado = true;
      _valor = v;
    });
    try {
      final r = await api.ajustar(v);
      EscuchandoAhora.i.ajusteCambiado(r);
      if (mounted) setState(() => _valor = r);
    } catch (e) {
      if (mounted) {
        setState(() => _valor = !v);
        Caudal.leer(context).avisar(_errorDe(e));
      }
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = _valor;
    if (v == null) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(bottom: Esp.s),
      decoration: BoxDecoration(color: C.superficie, borderRadius: BorderRadius.circular(16)),
      child: SwitchListTile(
        value: v,
        onChanged: _ocupado ? null : _cambiar,
        title: const Text('Mostrar lo que escucho', style: TextStyle(fontWeight: FontWeight.w700)),
        subtitle: const Text('Tus amigos ven en los mensajes, en tu perfil y en su lista de amigos qué canción suena ahora y pueden escuchar contigo. '
            'Nadie más lo ve.', style: estiloSecundario),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    );
  }
}

// ============================================================ lo que los dos aman

/// «Lo que los dos aman»: hasta 5 canciones que les gustan a los dos y «Escuchar nuestra mezcla» (lo común
/// primero y luego por turnos lo de cada uno). Respeta perfiles privados y estadísticas ocultas.
class LoQueLosDosAman extends StatefulWidget {
  const LoQueLosDosAman({super.key, required this.otro, required this.nombre, this.chat, this.color, this.cargar});

  /// El id de la otra persona.
  final String otro;
  final String nombre;

  /// El chat con ella, si lo hay (con una base vieja, la mezcla de siempre sale de ahí).
  final String? chat;
  final Color? color;

  /// Para pruebas: de dónde salen las coincidencias.
  final Future<EnComun> Function()? cargar;

  @override
  State<LoQueLosDosAman> createState() => _LoQueLosDosAmanState();
}

class _LoQueLosDosAmanState extends State<LoQueLosDosAman> {
  EnComun? _comun;
  bool _fallo = false;
  bool _armando = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _cargar());
  }

  Chat? get _chat {
    final s = Caudal.leer(context).cuenta.sesion;
    return s == null || s.acceso.isEmpty ? null : Chat(s);
  }

  Future<void> _cargar() async {
    try {
      final propio = widget.cargar;
      final c = _chat;
      final r = propio != null ? await propio() : (c == null ? null : await c.loQueLosDosAman(widget.otro));
      if (mounted) setState(() => _comun = r);
    } catch (_) {
      // sin red o con una base sin chat_musical.sql: no se muestra nada
      if (mounted) setState(() => _fallo = true);
    }
  }

  Future<void> _mezcla() async {
    final c = _chat;
    final s = Caudal.leer(context);
    if (c == null || _armando) return;
    setState(() => _armando = true);
    try {
      final m = await c.mezclaCon(widget.otro, chat: widget.chat);
      if (!mounted) return;
      if (m['permitido'] == false) {
        s.avisar(EnComun(permitido: false, motivo: '${m['motivo'] ?? ''}').explicacion(widget.nombre));
        return;
      }
      final mix = Chat.mixDeMezclaCon(m, widget.nombre, widget.chat ?? widget.otro);
      final pistas = [for (final p in mix['pistas'] as List) Map<String, dynamic>.from(p as Map)];
      if (pistas.isEmpty) {
        s.avisar('Aún no hay suficiente: escuchen un poco más de música los dos y vuelvan a probar.');
        return;
      }
      await s.reproductor.reproducirLista(pistas, contexto: {
        'tipo': 'mix', 'id': mix['id'], 'titulo': mix['titulo'], 'miniatura': mix['miniatura'],
      });
      s.avisar('Suena su mezcla: ${pistas.length} canciones, primero lo que aman los dos.');
    } catch (e) {
      s.avisar(_errorDe(e));
    } finally {
      if (mounted) setState(() => _armando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _comun;
    if (_fallo || r == null) return const SizedBox.shrink();
    final color = widget.color ?? C.acento;
    final s = Caudal.of(context);
    if (!r.permitido) {
      // solo se explica cuando hay algo que entender (privado u ocultas)
      if (r.motivo != 'privado' && r.motivo != 'ocultas') return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.m, Esp.lado, 0),
        child: Row(children: [
          const Icon(Icons.lock_outline_rounded, size: 16, color: C.texto3),
          const SizedBox(width: 6),
          Expanded(child: Text(r.explicacion(widget.nombre), style: estiloDetalle)),
        ]),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.m, Esp.lado, 0),
      child: Container(
        padding: const EdgeInsets.all(Esp.l),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          gradient: LinearGradient(colors: [color.withValues(alpha: 0.2), C.superficie],
              begin: Alignment.topLeft, end: Alignment.bottomRight),
          border: Border.all(color: color.withValues(alpha: 0.3)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.favorite_rounded, size: 18, color: color),
            const SizedBox(width: 6),
            const Expanded(child: Text('Lo que los dos aman', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
          ]),
          const SizedBox(height: 4),
          Text(
              r.canciones.isEmpty
                  ? 'Aún no tienen canciones favoritas en común. La mezcla les ayuda a descubrirse.'
                  : r.canciones.length == 1
                      ? 'Una canción que les encanta a los dos.'
                      : '${r.canciones.length} canciones que les encantan a los dos.',
              style: estiloSecundario),
          if (r.canciones.isNotEmpty) ...[
            const SizedBox(height: Esp.m),
            SizedBox(
              height: 150,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: r.canciones.length,
                separatorBuilder: (_, _) => const SizedBox(width: Esp.m),
                itemBuilder: (_, i) {
                  final p = r.canciones[i];
                  return Semantics(
                    button: true,
                    label: 'Escuchar ${p['titulo'] ?? ''} de ${p['artista'] ?? ''}',
                    excludeSemantics: true,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => s.reproducirPista(context, p),
                      onLongPress: () => s.hojaPista(context, p),
                      child: SizedBox(
                        width: 100,
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Portada(url: '${p['miniatura'] ?? ''}', lado: 100, radio: 12),
                          const SizedBox(height: 6),
                          Text('${p['titulo'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                          Text('${p['artista'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloDetalle),
                        ]),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
          const SizedBox(height: Esp.m),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: color, foregroundColor: _textoSobre(color)),
              onPressed: _armando ? null : _mezcla,
              icon: _armando
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.play_arrow_rounded),
              label: const Text('Escuchar nuestra mezcla'),
            ),
          ),
        ]),
      ),
    );
  }

  /// Texto blanco o negro, el que se lea mejor sobre [c].
  static Color _textoSobre(Color c) => c.computeLuminance() > 0.45 ? Colors.black : Colors.white;
}

/// «Ustedes dos» (botón «Mezcla» del chat): cuánto coinciden, lo que los dos aman y su mezcla.
Future<void> hojaUstedesDos(BuildContext context, {required ResumenChat chat}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: C.panel,
    showDragHandle: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (ctx) => SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: Esp.xl),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Esp.lado),
          child: Text('Tú y ${chat.visible}', style: estiloTituloSeccion.copyWith(fontSize: 20)),
        ),
        // la compatibilidad con su porqué; con una base vieja (o si no son amigos), la afinidad de siempre
        TarjetaCompatibilidad(
            otro: chat.otro, nombre: chat.visible, chat: chat.id, conLista: false, respaldo: _AfinidadChat(chat: chat)),
        LoQueLosDosAman(otro: chat.otro, nombre: chat.visible, chat: chat.id),
        Padding(
          padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.m, Esp.lado, 0),
          child: OutlinedButton.icon(
            onPressed: () => _verMezcla(ctx, chat),
            icon: const Icon(Icons.queue_music_rounded, size: 18),
            label: const Text('Ver la mezcla como lista'),
          ),
        ),
      ]),
    ),
  );
}

Future<void> _verMezcla(BuildContext context, ResumenChat chat) async {
  final s = Caudal.leer(context);
  final sesion = s.cuenta.sesion;
  if (sesion == null || sesion.acceso.isEmpty) return;
  try {
    final m = await Chat(sesion).mezclaCon(chat.otro, chat: chat.id);
    if (!context.mounted) return;
    if (m['permitido'] == false) {
      s.avisar(EnComun(permitido: false, motivo: '${m['motivo'] ?? ''}').explicacion(chat.visible));
      return;
    }
    final mix = Chat.mixDeMezclaCon(m, chat.visible, chat.id);
    if ((mix['pistas'] as List).isEmpty) {
      s.avisar('Aún no hay suficiente: escuchen un poco más de música los dos y vuelvan a probar.');
      return;
    }
    Navigator.of(context).pop();
    s.abrirElemento(context, mix);
  } catch (e) {
    s.avisar(_errorDe(e));
  }
}

/// «Coinciden en un X %» dentro de la hoja del chat (de la misma mezcla).
class _AfinidadChat extends StatefulWidget {
  const _AfinidadChat({required this.chat});
  final ResumenChat chat;

  @override
  State<_AfinidadChat> createState() => _AfinidadChatState();
}

class _AfinidadChatState extends State<_AfinidadChat> {
  int? _afinidad;
  List<String> _artistas = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _cargar());
  }

  Future<void> _cargar() async {
    final sesion = Caudal.leer(context).cuenta.sesion;
    if (sesion == null || sesion.acceso.isEmpty) return;
    try {
      final m = await Chat(sesion).mezclaCon(widget.chat.otro, chat: widget.chat.id);
      if (!mounted || m['permitido'] == false) return;
      setState(() {
        _afinidad = (m['afinidad'] as num?)?.toInt();
        _artistas = [for (final a in (m['artistas_comunes'] as List? ?? const [])) '$a'];
      });
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final v = _afinidad;
    if (v == null) return const SizedBox(height: Esp.s);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.m, Esp.lado, 0),
      child: Row(children: [
        SizedBox(
          width: 52,
          height: 52,
          child: Stack(alignment: Alignment.center, children: [
            CircularProgressIndicator(value: v.clamp(0, 100) / 100, strokeWidth: 5, color: C.acento, backgroundColor: C.superficie3),
            Text('$v%', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900)),
          ]),
        ),
        const SizedBox(width: Esp.m),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Coinciden en un $v %', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            if (_artistas.isNotEmpty)
              Text('Los dos escuchan a ${_artistas.take(3).join(', ')}',
                  maxLines: 2, overflow: TextOverflow.ellipsis, style: estiloSecundario),
          ]),
        ),
      ]),
    );
  }
}
