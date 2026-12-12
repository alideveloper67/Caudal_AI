// Historias musicales de 24 horas (ver lib/nucleo/historias.dart y supabase/historias.sql): el aro de
// color alrededor de la foto cuando hay historias sin ver, el visor a pantalla completa (barra de
// progreso por historia, tocar para pasar, mantener para pausar, deslizar hacia abajo para cerrar),
// el creador (buscador, el tramo sobre una barra con la letra marcada, vista previa en vivo, texto,
// emoji y estilo), «Visto por», responder (llega por el chat) y la tarjeta de la respuesta en el chat.
//
// Nada es un video: el lienzo dibuja la historia en vivo (carátula, colores y la letra del tramo
// encendiéndose a su tiempo) mientras el reproductor de la app suena el fragmento. Al abrir el visor
// se guarda lo que sonaba y al cerrarlo vuelve tal cual (SonidoHistorias).

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../nucleo/coleccion.dart' show Json;
import '../../nucleo/disenos.dart';
import '../../nucleo/historias.dart';
import '../../nucleo/letras_cache.dart';
import '../../nucleo/nube.dart' show Sesion;
import '../../nucleo/perfil_social.dart' show Etiquetas, PersonaBreve, RespuestaNota;
import '../../nucleo/social.dart';
import '../../reproduccion/reproductor.dart';
import '../comunes.dart';
import '../premium/dedicatoria_ui.dart' show controlDeReproductor, estiloDedicatoria;
import '../premium/elegir_cancion.dart';
import '../reproductor/paleta_portada.dart';
import '../reproductor/traduccion_historia.dart';
import '../servicios.dart';
import '../tema.dart';
import 'compartir_letra.dart';
import 'etiquetar_amigos.dart';
import 'perfil_comun.dart';
import '../plataforma.dart' show Haptico;
import 'perfil_social_ui.dart' show haceCuanto, animacionesActivas, BotonMeGusta, colorMeGusta;
import '../../nucleo/duracion_segura.dart';
import '../../nucleo/ahorro.dart' show Ahorro;
import '../../nucleo/premium.dart' show Premium;
import 'donar.dart' show AvisoDonar;
import '../../nucleo/historias_destacadas.dart' show DestacadasApi;
import 'historias_destacadas_ui.dart' show destacarHistoria;

part 'historias_disenos.dart';
part 'historias_disenos_donador.dart';

// ============================================================ el reproductor de la app

/// Lo que sonaba al abrir las historias, para devolverlo igual al cerrar.
class _FotoCola {
  _FotoCola(Reproductor r)
      : actual = r.actual!,
        secuencia = List.of(r.secuencia),
        original = List.of(r.original),
        proximas = List.of(r.proximas),
        pos = r.pos,
        contexto = r.contexto,
        aleatorio = r.aleatorio,
        modo = r.modo,
        posicion = r.posicion.value,
        duracion = r.duracion.value;

  final Json actual;
  final List<Json> secuencia;
  final List<Json> original;
  final List<Json> proximas;
  final int pos;
  final Json? contexto;
  final bool aleatorio;
  final String modo;
  final Duration posicion;
  final Duration duracion;
}

/// Une [SonidoHistorias] con el reproductor de la app. Como la canción de presentación del
/// escritorio (recordar_cola / devolver_cola): la cola vuelve parada en su punto y, si sonaba, sigue.
ControlHistoria controlDeHistorias(Reproductor r) => ControlHistoria(
      fragmento: controlDeReproductor(r),
      ocupado: () => r.estado == EstadoRepro.sonando || r.estado == EstadoRepro.cargando,
      reanudar: r.reanudar,
      disponible: () => !r.cast.activo,
      tomarCola: () => r.actual == null ? null : _FotoCola(r),
      devolverCola: (foto, seguir) async {
        final f = foto as _FotoCola;
        await r.detener();
        // lo último que avise el motor del fragmento ya no pisa la posición devuelta
        await Future<void>.delayed(const Duration(milliseconds: 120));
        r
          ..secuencia = List.of(f.secuencia)
          ..original = List.of(f.original)
          ..pos = f.pos.clamp(0, math.max(0, f.secuencia.length - 1))
          ..contexto = f.contexto
          ..aleatorio = f.aleatorio
          ..modo = f.modo
          ..actual = f.actual
          ..proximas = List.of(f.proximas);
        r.posicion.value = f.posicion;
        r.duracion.value = f.duracion;
        // un solo aviso para que todo se repinte con la cola devuelta
        if (r.proximas.isEmpty) {
          r.vaciarProximas();
        } else {
          r.insertarProxima(0, r.proximas.removeAt(0));
        }
        if (seguir) await r.reanudar();
      },
    );

HistoriasApi? historiasApiDe(BuildContext context) {
  try {
    final Sesion? s = Caudal.leer(context).cuenta.sesion;
    return s == null || s.acceso.isEmpty ? null : HistoriasApi.de(s);
  } catch (_) {
    return null;
  }
}

// ============================================================ colores

/// Los colores de una historia: los de la carátula («portada») o los del estilo elegido.
class ColoresHistoria {
  const ColoresHistoria(this.fondo, this.acento);
  final List<Color> fondo;
  final Color acento;

  static ColoresHistoria de(String estilo, PaletaPortada? paleta) {
    if (DisenosHistoria.esExclusivo(estilo)) return _coloresExclusivo(estilo);
    if (DisenosHistoria.nuevos.contains(estilo)) return _coloresDiseno(estilo, paleta ?? PaletaPortada.neutra);
    if (estilo == 'portada') {
      final p = paleta ?? PaletaPortada.neutra;
      return ColoresHistoria([
        Color.lerp(p.fondo, Colors.black, 0.35)!,
        p.fondo,
        Color.lerp(p.contraste, p.acento, 0.25)!,
      ], p.acento);
    }
    final e = estiloDedicatoria(estilo);
    return ColoresHistoria(e.fondo, e.acento);
  }

  static String nombre(String estilo) => DisenosHistoria.nombre(estilo);
}

/// La paleta de una carátula sin romper nada si la imagen no carga.
Future<PaletaPortada?> _paletaSegura(String url) async {
  if (url.isEmpty) return null;
  final hecha = paletaEnCache(url);
  if (hecha != null) return hecha;
  try {
    return await paletaDe(url).timeout(const Duration(seconds: 4));
  } catch (_) {
    return null;
  }
}

// ============================================================ el aro

/// Los colores del aro de historias sin ver (cálidos, distintos del Aro Caudal).
const coloresAroHistorias = [Color(0xFFFFC857), Color(0xFFFF7A45), Color(0xFFFF4FA3), Color(0xFF7C5CFF), Color(0xFFFFC857)];

/// El aro alrededor de la foto: de color y girando despacio si hay historias sin ver; fino y gris si
/// ya se vieron todas. Sin historias no dibuja nada (deja la foto igual).
class AroHistorias extends StatefulWidget {
  const AroHistorias({super.key, required this.child, this.hay = true, this.sinVer = true, this.radio = 30,
      this.grosor = 3, this.alPulsar, this.etiqueta});

  final Widget child;

  /// ¿Tiene historias? Si no, solo se ve [child].
  final bool hay;
  final bool sinVer;

  /// El radio de la foto que envuelve.
  final double radio;
  final double grosor;
  final VoidCallback? alPulsar;
  final String? etiqueta;

  @override
  State<AroHistorias> createState() => _AroHistoriasState();
}

class _AroHistoriasState extends State<AroHistorias> with SingleTickerProviderStateMixin {
  late final AnimationController _giro = AnimationController(vsync: this, duration: const Duration(seconds: 5));

  void _ajustar() {
    if (widget.hay && widget.sinVer && animacionesActivas(context)) {
      if (!_giro.isAnimating) _giro.repeat();
    } else {
      _giro.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ajustar();
  }

  @override
  void didUpdateWidget(AroHistorias old) {
    super.didUpdateWidget(old);
    _ajustar();
  }

  @override
  void dispose() {
    _giro.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.hay) return widget.child;
    final hueco = widget.grosor + 3;
    final lado = (widget.radio + hueco) * 2;
    final aro = SizedBox(
      width: lado,
      height: lado,
      child: Stack(alignment: Alignment.center, children: [
        RepaintBoundary(
          child: AnimatedBuilder(
            animation: _giro,
            builder: (_, _) => CustomPaint(
              size: Size.square(lado),
              painter: _PintorAroHistorias(giro: _giro.value * 2 * math.pi, grosor: widget.grosor, sinVer: widget.sinVer),
            ),
          ),
        ),
        widget.child,
      ]),
    );
    return Semantics(
      button: widget.alPulsar != null,
      label: widget.etiqueta ?? (widget.sinVer ? 'Tiene historias sin ver' : 'Historias ya vistas'),
      child: widget.alPulsar == null ? aro : GestureDetector(behavior: HitTestBehavior.opaque, onTap: widget.alPulsar, child: aro),
    );
  }
}

class _PintorAroHistorias extends CustomPainter {
  _PintorAroHistorias({required this.giro, required this.grosor, required this.sinVer});
  final double giro;
  final double grosor;
  final bool sinVer;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2 - grosor / 2 - 0.5;
    final rect = Rect.fromCircle(center: c, radius: r);
    if (!sinVer) {
      canvas.drawCircle(c, r, Paint()
        ..color = C.texto3.withValues(alpha: 0.75)
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.4, grosor * 0.55));
      return;
    }
    final degradado = SweepGradient(colors: coloresAroHistorias, transform: GradientRotation(giro));
    canvas.drawCircle(c, r, Paint()
      ..shader = degradado.createShader(rect)
      ..style = PaintingStyle.stroke
      ..strokeWidth = grosor + 3
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5));
    canvas.drawCircle(c, r, Paint()
      ..shader = degradado.createShader(rect)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = grosor);
  }

  @override
  bool shouldRepaint(_PintorAroHistorias old) => old.giro != giro || old.grosor != grosor || old.sinVer != sinVer;
}

/// El botoncito «+» para crear una historia (sobre la foto propia): degradado de los colores de las
/// historias, un halo suave y, si todavía no hay ninguna, un latido lento que invita a tocarlo. El
/// área táctil es mayor que el dibujo (48 px como mínimo) para que el dedo no falle.
class BotonNuevaHistoria extends StatefulWidget {
  const BotonNuevaHistoria({super.key, required this.alPulsar, this.lado = 24, this.latir = false});
  final VoidCallback alPulsar;
  final double lado;

  /// Latir despacio (cuando aún no hay historias propias).
  final bool latir;

  @override
  State<BotonNuevaHistoria> createState() => _BotonNuevaHistoriaState();
}

class _BotonNuevaHistoriaState extends State<BotonNuevaHistoria> with SingleTickerProviderStateMixin {
  late final AnimationController _latido = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));
  bool _apretado = false;

  void _ajustar() {
    if (widget.latir && animacionesActivas(context)) {
      if (!_latido.isAnimating) _latido.repeat(reverse: true);
    } else {
      _latido
        ..stop()
        ..value = 0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ajustar();
  }

  @override
  void didUpdateWidget(BotonNuevaHistoria old) {
    super.didUpdateWidget(old);
    _ajustar();
  }

  @override
  void dispose() {
    _latido.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lado = widget.lado;
    return Semantics(
      button: true,
      label: 'Nueva historia',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _apretado = true),
        onTapCancel: () => setState(() => _apretado = false),
        onTapUp: (_) => setState(() => _apretado = false),
        onTap: () {
          HapticFeedback.selectionClick();
          widget.alPulsar();
        },
        child: SizedBox.square(
          dimension: lado + 8,
          child: Center(
            child: AnimatedBuilder(
              animation: _latido,
              builder: (_, hijo) {
                final v = Curves.easeInOut.transform(_latido.value);
                return AnimatedScale(
                  duration: Mov.rapido,
                  scale: _apretado ? 0.86 : 1 + 0.07 * v,
                  child: Container(
                    width: lado,
                    height: lado,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFFFFC857), Color(0xFFFF7A45), Color(0xFFFF4FA3), Color(0xFF7C5CFF)],
                      ),
                      border: Border.all(color: C.fondo, width: lado >= 28 ? 3 : 2.5),
                      boxShadow: [
                        BoxShadow(color: const Color(0xFFFF4FA3).withValues(alpha: 0.35 + 0.25 * v), blurRadius: 8 + 8 * v),
                      ],
                    ),
                    child: hijo,
                  ),
                );
              },
              child: Icon(Icons.add_rounded, size: lado * 0.68, color: Colors.white),
            ),
          ),
        ),
      ),
    );
  }
}

// ============================================================ el aro en el perfil

/// La foto del perfil con sus historias: pregunta las historias de [usuario], les pone el aro y al
/// tocar abre el visor. En el propio, además, el «+» para crear una. Sin sesión, sin historias o sin
/// el servidor actualizado, deja la foto como estaba.
class HistoriasEnAvatar extends StatefulWidget {
  const HistoriasEnAvatar({super.key, required this.usuario, required this.child, this.propio = false,
      this.puedeResponder = false, this.radio = 58, this.api, this.grupo});

  final String usuario;
  final Widget child;
  final bool propio;

  /// Solo los amigos responden (el servidor lo comprueba igual).
  final bool puedeResponder;

  /// El radio de lo que envuelve.
  final double radio;

  /// Para las pruebas: la API y/o el grupo ya cargado.
  final HistoriasApi? api;
  final GrupoHistorias? grupo;

  @override
  State<HistoriasEnAvatar> createState() => _HistoriasEnAvatarState();
}

class _HistoriasEnAvatarState extends State<HistoriasEnAvatar> {
  HistoriasApi? _api;
  late GrupoHistorias? _grupo = widget.grupo;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_api != null) return;
    _api = widget.api ?? historiasApiDe(context);
    if (_grupo == null) _cargar();
  }

  Future<void> _cargar() async {
    final api = _api;
    if (api == null || widget.usuario.isEmpty) return;
    try {
      final g = await api.de(widget.usuario);
      if (mounted) setState(() => _grupo = g);
    } catch (_) {}
  }

  Future<void> _ver() async {
    final g = _grupo;
    final api = _api;
    if (g == null || g.vacio || api == null) return;
    final r = await abrirHistorias(context, grupos: [g], api: api, puedeResponder: (_) => widget.puedeResponder);
    if (!mounted) return;
    if (r != null) setState(() => _grupo = r.isEmpty ? null : r.first);
    if (widget.propio) _cargar();
  }

  Future<void> _crear() async {
    final api = _api;
    if (api == null) return;
    final h = await crearHistoria(context, api);
    if (h != null && mounted) _cargar();
  }

  @override
  Widget build(BuildContext context) {
    final g = _grupo;
    final hay = g != null && !g.vacio;
    Widget foto = AroHistorias(
      hay: hay,
      sinVer: g?.haySinVer ?? false,
      radio: widget.radio,
      grosor: 3.5,
      alPulsar: hay ? _ver : null,
      etiqueta: hay ? (widget.propio ? 'Ver mis historias' : 'Ver sus historias') : null,
      child: widget.child,
    );
    if (widget.propio && _api != null) {
      // el «+» queda DENTRO del Stack (con un margen alrededor de la foto): fuera de sus límites no
      // le llegarían los toques
      foto = Stack(children: [
        Padding(padding: const EdgeInsets.all(6), child: foto),
        Positioned(
          right: hay ? 6 : 0,
          bottom: hay ? 6 : 0,
          child: BotonNuevaHistoria(alPulsar: _crear, lado: 34, latir: !hay),
        ),
      ]);
    }
    return foto;
  }
}

// ============================================================ el lienzo

/// Una historia dibujada en vivo: fondo con sus colores (y la carátula desenfocada), la carátula,
/// el título, la letra del tramo encendiéndose a su tiempo, y el texto con su emoji. [ms] es cuánto
/// lleva sonando el fragmento. Sirve igual para el visor y para la vista previa del creador.
///
/// Los diseños nuevos (vinilo, neón, cristal…) se dibujan en historias_disenos.dart; un estilo que
/// no se conoce ya llega aquí como «portada» (ver [PaletaHistorias.estiloValido]).
class LienzoHistoria extends StatelessWidget {
  const LienzoHistoria({super.key, required this.historia, required this.ms, this.paleta, this.animar = true, this.ligero = false});

  final Historia historia;
  final int ms;
  final PaletaPortada? paleta;
  final bool animar;

  /// Miniatura (el selector del creador): sin el desenfoque grande de la carátula.
  final bool ligero;

  static bool _fuentesPedidas = false;

  @override
  Widget build(BuildContext context) {
    final h = historia;
    final colores = ColoresHistoria.de(h.estilo, paleta);
    final exclusivo = DisenosHistoria.esExclusivo(h.estilo);
    final nuevo = DisenosHistoria.nuevos.contains(h.estilo);
    if (nuevo && !_fuentesPedidas) {
      _fuentesPedidas = true;
      unawaited(cargarFuentesDisenos());
    }
    return LayoutBuilder(builder: (context, caja) {
      final ancho = caja.maxWidth.isFinite ? caja.maxWidth : 400.0;
      final alto = caja.maxHeight.isFinite ? caja.maxHeight : ancho * 16 / 9;
      if (exclusivo) {
        // los exclusivos se quedan quietos también con el ahorro de batería
        return _DisenoExclusivo(_Lienzo(
            h: h, ms: ms, p: paleta ?? PaletaPortada.neutra, animar: animar && !Ahorro.i.activo, ancho: ancho, alto: alto,
            ligero: ligero));
      }
      final lienzo = _Lienzo(
          h: h, ms: ms, p: paleta ?? PaletaPortada.neutra, animar: animar, ancho: ancho, alto: alto, ligero: ligero);
      if (nuevo) return _DisenoHistoria(lienzo);
      // la carátula y los degradados de siempre: su color propio con la misma retícula que los demás
      return _DisenoClasico(lienzo, colores);
    });
  }
}
/// La letra del tramo: la línea que suena grande y encendida (palabra a palabra se va llenando), la
/// anterior apagándose arriba y la siguiente asomando abajo.
class _LetraViva extends StatelessWidget {
  const _LetraViva({required this.letra, required this.indice, required this.ms, required this.k, required this.acento,
      required this.animar, this.tinta = Colors.white, this.brillo, this.peso = FontWeight.w900,
      this.izquierda = false, this.escala = 1});
  final List<(int, String)> letra;
  final int indice;
  final int ms;
  final double k;
  final Color acento;
  final bool animar;

  /// El color de las letras (los diseños claros la quieren oscura).
  final Color tinta;

  /// El resplandor de la línea que suena; null = el acento si la tinta es blanca, nada si no.
  final Color? brillo;
  final FontWeight peso;
  final bool izquierda;
  final double escala;

  @override
  Widget build(BuildContext context) {
    if (letra.isEmpty) {
      // sin letra: unas barras que bailan con el fragmento
      return Center(child: _Barras(t: ms / 1000.0, color: acento, k: k, animar: animar));
    }
    final actual = indice >= 0 ? letra[indice].$2 : '';
    final siguiente = indice + 1 < letra.length ? letra[indice + 1].$2 : '';
    final anterior = indice > 0 ? letra[indice - 1].$2 : '';
    // cuánto va de la línea actual (para llenarla de color)
    final ini = indice >= 0 ? letra[indice].$1 : 0;
    final fin = indice + 1 < letra.length ? letra[indice + 1].$1 : ini + 4000;
    final avance = indice < 0 ? 0.0 : ((ms - ini) / math.max(400, fin - ini)).clamp(0.0, 1.0);
    final clara = tinta.computeLuminance() > 0.5;
    final resplandor = brillo ?? (clara ? acento : null);
    final alinear = izquierda ? TextAlign.left : TextAlign.center;
    final grande = TextStyle(fontSize: 26 * k * escala, fontWeight: peso, height: 1.18,
        letterSpacing: -0.3 * escala);
    // centrada si cabe; si no (letra muy grande en pantalla chica), se recorta en vez de desbordar
    return LayoutBuilder(
      builder: (_, caja) => SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: caja.maxHeight.isFinite ? caja.maxHeight : 0),
          child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: izquierda ? CrossAxisAlignment.start : CrossAxisAlignment.center,
              children: [
      AnimatedOpacity(
        duration: Mov.normal,
        opacity: anterior.isEmpty ? 0 : 0.38,
        child: Text(anterior, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: alinear,
            style: TextStyle(fontSize: 15 * k * math.max(1, escala * 0.8), fontWeight: FontWeight.w700, color: tinta)),
      ),
      SizedBox(height: 10 * k),
      AnimatedSwitcher(
        duration: animar ? const Duration(milliseconds: 380) : Duration.zero,
        switchInCurve: Mov.curvaEntrada,
        layoutBuilder: (actualHijo, previos) => Stack(
          alignment: izquierda ? Alignment.centerLeft : Alignment.center,
          children: [...previos, ?actualHijo],
        ),
        transitionBuilder: (hijo, a) => FadeTransition(
          opacity: a,
          child: SlideTransition(position: Tween(begin: const Offset(0, 0.35), end: Offset.zero).animate(a), child: hijo),
        ),
        child: actual.isEmpty
            ? SizedBox(key: const ValueKey(-1), height: 30 * k)
            : ShaderMask(
                key: ValueKey(indice),
                blendMode: BlendMode.srcATop,
                shaderCallback: (r) => LinearGradient(
                  colors: [tinta, tinta, tinta.withValues(alpha: clara ? 0.55 : 0.4)],
                  stops: [0, avance, math.min(1, avance + 0.08)],
                ).createShader(r),
                child: Text(actual,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    textAlign: alinear,
                    style: grande.copyWith(color: tinta, shadows: [
                      if (resplandor != null) Shadow(color: resplandor.withValues(alpha: 0.45 * resplandor.a), blurRadius: 14 * k),
                      if (clara) Shadow(color: Colors.black.withValues(alpha: 0.35), blurRadius: 4 * k, offset: Offset(0, 2 * k)),
                    ])),
              ),
      ),
      TraduccionVersoHistoria(letra: letra, indice: indice, k: k, animar: animar, color: tinta, alinear: alinear),
      SizedBox(height: 10 * k),
      AnimatedOpacity(
        duration: Mov.normal,
        opacity: siguiente.isEmpty ? 0 : 0.55,
        child: Text(siguiente, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: alinear,
            style: TextStyle(fontSize: 16 * k * math.max(1, escala * 0.8), fontWeight: FontWeight.w800, color: tinta)),
      ),
    ]),
        ),
      ),
    );
  }
}

class _Barras extends StatelessWidget {
  const _Barras({required this.t, required this.color, required this.k, required this.animar});
  final double t;
  final Color color;
  final double k;
  final bool animar;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (var i = 0; i < 9; i++)
          Container(
            margin: EdgeInsets.symmetric(horizontal: 2.5 * k),
            width: 6 * k,
            height: (10 + 34 * (animar ? (0.5 + 0.5 * math.sin(t * 5 + i * 0.9)).abs() : 0.5)) * k,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(3 * k),
              gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter,
                  colors: [color, Color.lerp(color, Colors.white, 0.6)!]),
            ),
          ),
      ]);
}

// ============================================================ el visor

/// Abre el visor a pantalla completa con [grupos] (empieza en la persona [grupo], en su primera sin
/// ver). Devuelve los grupos como quedaron (con lo visto marcado y lo borrado quitado), o null.
Future<List<GrupoHistorias>?> abrirHistorias(
  BuildContext context, {
  required List<GrupoHistorias> grupos,
  required HistoriasApi api,
  int grupo = 0,
  bool Function(GrupoHistorias g)? puedeResponder,
  SonidoHistorias? sonido,
  AccionesDestacada? destacadas,
}) {
  if (grupos.every((g) => g.vacio)) return Future.value(null);
  return Navigator.of(context, rootNavigator: true).push<List<GrupoHistorias>>(PageRouteBuilder(
    opaque: false,
    barrierColor: Colors.black,
    transitionDuration: animacionesActivas(context) ? Mov.entrada : Duration.zero,
    reverseTransitionDuration: animacionesActivas(context) ? Mov.normal : Duration.zero,
    pageBuilder: (_, _, _) => VisorHistorias(
        grupos: grupos, grupo: grupo, api: api, puedeResponder: puedeResponder, sonido: sonido, destacadas: destacadas),
    transitionsBuilder: (_, a, _, hijo) {
      final c = CurvedAnimation(parent: a, curve: Mov.curvaEntrada);
      return FadeTransition(opacity: c, child: ScaleTransition(scale: Tween(begin: 0.94, end: 1.0).animate(c), child: hijo));
    },
  ));
}

/// Lo que se hace con una historia destacada desde el visor (historias_destacadas_ui.dart lo arma).
/// Cada acción devuelve true si salió bien.
class AccionesDestacada {
  const AccionesDestacada({this.quitar, this.portada, this.reportar});
  final Future<bool> Function(GrupoHistorias g, Historia h)? quitar;
  final Future<bool> Function(GrupoHistorias g, Historia h)? portada;
  final Future<bool> Function(Historia h)? reportar;
}

class VisorHistorias extends StatefulWidget {
  const VisorHistorias({
    super.key,
    required this.grupos,
    required this.api,
    this.grupo = 0,
    this.puedeResponder,
    this.sonido,
    this.conSonido = true,
    this.conPaleta = true,
    this.destacadas,
    this.destacadasApi,
  });

  final List<GrupoHistorias> grupos;
  final HistoriasApi? api;
  final int grupo;
  final bool Function(GrupoHistorias g)? puedeResponder;

  /// Lo que se puede hacer con una historia destacada (quitarla, ponerla de portada, reportarla).
  final AccionesDestacada? destacadas;

  /// Para «Destacar» una historia mía (sin esto se usa la de la sesión).
  final DestacadasApi? destacadasApi;

  /// Para las pruebas: el sonido a usar (o [conSonido] falso para no tocar el reproductor).
  final SonidoHistorias? sonido;
  final bool conSonido;
  final bool conPaleta;

  @override
  State<VisorHistorias> createState() => VisorHistoriasState();
}

class VisorHistoriasState extends State<VisorHistorias> with SingleTickerProviderStateMixin {
  late final SecuenciaHistorias sec = SecuenciaHistorias(widget.grupos, grupo: widget.grupo);
  late final AnimationController progreso = AnimationController(vsync: this)
    ..addStatusListener((e) {
      if (e == AnimationStatus.completed) siguiente();
    });
  SonidoHistorias? _sonido;
  bool cargando = false;
  bool pausado = false;
  bool _mantenido = false;
  bool _escribiendo = false;
  bool _cerrando = false;
  bool _ocupado = false;
  double _arrastre = 0;
  int _marca = 0;
  PaletaPortada? _paleta;
  String? aviso;
  Timer? _relojAviso;
  final _campo = TextEditingController();
  final _foco = FocusNode();

  @override
  void initState() {
    super.initState();
    _foco.addListener(() {
      final f = _foco.hasFocus;
      if (f == _escribiendo) return;
      setState(() => _escribiendo = f);
      f ? _pausar() : _seguir();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (widget.conSonido) {
        try {
          _sonido = widget.sonido ?? SonidoHistorias(controlDeHistorias(Caudal.leer(context).reproductor));
        } catch (_) {
          _sonido = widget.sonido;
        }
        await _sonido?.abrir();
      }
      if (mounted && !sec.vacia) _empezar();
    });
  }

  @override
  void dispose() {
    _marca++;
    _relojAviso?.cancel();
    progreso.dispose();
    _campo.dispose();
    _foco.dispose();
    // por si se cerró con el botón «atrás» del sistema: lo de antes vuelve igual
    unawaited(_sonido?.cerrar());
    super.dispose();
  }

  Historia get actual => sec.actual;

  Future<void> _empezar() async {
    if (sec.vacia || _cerrando) return;
    final h = sec.actual;
    final marca = ++_marca;
    progreso
      ..stop()
      ..duration = h.largo
      ..value = 0;
    // las destacadas no se anotan como vistas ni llevan me gusta (su id no es el de una historia de 24 h)
    if (!h.esMia && !h.vista && !h.destacada) unawaited(widget.api?.ver(h.id));
    if (!h.destacada) _cargarLikes(h.id);
    sec.marcarVista();
    setState(() {
      cargando = _sonido != null;
      _paleta = widget.conPaleta ? paletaEnCache(h.cancion.miniatura) : null;
    });
    if (widget.conPaleta && _paleta == null) {
      unawaited(_paletaSegura(h.cancion.miniatura).then((p) {
        if (mounted && marca == _marca && p != null) setState(() => _paleta = p);
      }));
    }
    final s = _sonido;
    if (s != null) {
      s.soltar();
      await s.sonar(h);
      if (!mounted || marca != _marca) return;
      if (pausado) await s.pausar();
    }
    setState(() => cargando = false);
    if (!pausado) progreso.forward();
  }

  void siguiente() {
    if (_cerrando) return;
    if (sec.siguiente()) {
      _empezar();
    } else {
      cerrar();
    }
  }

  void anterior() {
    if (_cerrando) return;
    if (!sec.anterior()) progreso.value = 0;
    _empezar();
  }

  void _persona(bool adelante) {
    if (_cerrando) return;
    final ok = adelante ? sec.siguientePersona() : sec.anteriorPersona();
    if (ok) {
      _empezar();
    } else if (adelante) {
      cerrar();
    }
  }

  void _pausar() {
    if (pausado) return;
    pausado = true;
    progreso.stop();
    unawaited(_sonido?.pausar());
    if (mounted) setState(() {});
  }

  void _seguir() {
    if (!pausado || _escribiendo || _ocupado) return;
    pausado = false;
    if (!cargando) progreso.forward();
    unawaited(_sonido?.reanudar());
    if (mounted) setState(() {});
  }

  Future<void> cerrar() async {
    if (_cerrando) return;
    _cerrando = true;
    _marca++;
    progreso.stop();
    await _sonido?.cerrar();
    if (mounted) Navigator.of(context).maybePop(sec.grupos);
  }

  /// Algo que abre una hoja encima: la historia se queda en pausa mientras tanto.
  Future<T?> _conPausa<T>(Future<T?> Function() accion) async {
    _ocupado = true;
    _pausar();
    try {
      return await accion();
    } finally {
      _ocupado = false;
      if (mounted) _seguir();
    }
  }

  /// Los me gusta de cada historia (null = el servidor no los tiene o no se pueden ver: sin corazón).
  final Map<int, MeGustaHistoria?> likes = {};
  final Set<int> _dandoLike = {};

  void _cargarLikes(int id) {
    final api = widget.api;
    if (api == null || likes.containsKey(id)) return;
    likes[id] = null;
    unawaited(api.likes(id).then((l) {
      if (mounted && l != null) setState(() => likes[id] = l);
    }));
  }

  /// El corazón: se pinta al momento; si el servidor no lo acepta, vuelve como estaba (sin avisos).
  Future<void> _meGusta() async {
    final api = widget.api;
    final h = actual;
    final antes = likes[h.id];
    if (api == null || antes == null || _dandoLike.contains(h.id)) return;
    final si = !antes.meGusta;
    _dandoLike.add(h.id);
    setState(() => likes[h.id] = antes.con(si));
    try {
      final r = await api.meGusta(h.id, si);
      if (mounted && r != null) setState(() => likes[h.id] = r);
    } catch (_) {
      if (mounted) setState(() => likes[h.id] = antes);
    } finally {
      _dandoLike.remove(h.id);
    }
  }

  Future<void> _verLikes() async {
    final api = widget.api;
    if (api == null) return;
    final h = actual;
    await _conPausa(() => showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          backgroundColor: C.panel,
          shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
          builder: (_) => HojaMeGusta(cargar: () => api.likes(h.id)),
        ));
  }

  Future<void> _responder(String texto) async {
    final api = widget.api;
    final t = PaletaHistorias.limpiarRespuesta(texto);
    if (api == null || t.isEmpty) return;
    final h = actual;
    final nombre = sec.actualGrupo.persona.visible;
    _campo.clear();
    _foco.unfocus();
    try {
      await api.responder(h.id, t);
      if (mounted) _avisar('Enviado. A $nombre le llega por el chat.');
    } catch (e) {
      if (mounted) _avisar(Social.error(e));
    }
  }

  /// Un aviso dentro del visor (los de la app quedarían tapados por la pantalla completa).
  void _avisar(String t) {
    _relojAviso?.cancel();
    setState(() => aviso = t);
    _relojAviso = Timer(const Duration(milliseconds: 2600), () {
      if (mounted) setState(() => aviso = null);
    });
  }

  Future<void> _verVistas() async {
    final api = widget.api;
    if (api == null) return;
    final h = actual;
    await _conPausa(() => showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          backgroundColor: C.panel,
          shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
          builder: (_) => HojaVistoPor(cargar: () => api.vistas(h.id)),
        ));
  }

  Future<void> _borrar() async {
    final api = widget.api;
    if (api == null) return;
    final h = actual;
    final si = await _conPausa(() => showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('¿Borrar esta historia?'),
            content: const Text('Desaparece ya para todos. No se puede deshacer.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
              FilledButton(
                onPressed: () => Navigator.pop(c, true),
                style: FilledButton.styleFrom(backgroundColor: C.error, foregroundColor: Colors.white),
                child: const Text('Borrar'),
              ),
            ],
          ),
        ));
    if (si != true || !mounted) return;
    try {
      await api.borrar(h.id);
    } catch (e) {
      if (mounted) _avisar(Social.error(e));
      return;
    }
    if (!mounted) return;
    _avisar('Historia borrada.');
    if (sec.quitarActual()) {
      _empezar();
    } else {
      cerrar();
    }
  }

  /// Guardar esta historia mía en una destacada (beneficio de donador; sin él, la invitación).
  Future<void> _destacar() async {
    final h = actual;
    final r = await _conPausa(() => destacarHistoria(context, h, api: widget.destacadasApi));
    if (mounted && r != null) _avisar(r);
  }

  Future<void> _quitarDestacada() async {
    final f = widget.destacadas?.quitar;
    if (f == null) return;
    final g = sec.actualGrupo;
    final h = actual;
    final si = await _conPausa(() => confirmar(context, '¿Quitarla de «${g.titulo}»?',
        'Deja de verse en esta destacada. La historia de 24 horas no se toca.', si: 'Quitar'));
    if (si != true || !mounted) return;
    bool ok;
    try {
      ok = await f(g, h);
    } catch (e) {
      if (mounted) _avisar(Social.error(e));
      return;
    }
    if (!ok || !mounted) return;
    _avisar('Quitada de «${g.titulo}».');
    if (sec.quitarActual()) {
      _empezar();
    } else {
      cerrar();
    }
  }

  Future<void> _portadaDestacada() async {
    final f = widget.destacadas?.portada;
    if (f == null) return;
    final g = sec.actualGrupo;
    try {
      if (await f(g, actual) && mounted) _avisar('Ahora es la portada de «${g.titulo}».');
    } catch (e) {
      if (mounted) _avisar(Social.error(e));
    }
    if (mounted) _seguir();
  }

  Future<void> _reportarDestacada() async {
    final f = widget.destacadas?.reportar;
    if (f == null) return;
    final h = actual;
    final si = await _conPausa(() => confirmar(context, '¿Reportar esta historia?',
        'Si varias personas la reportan, se oculta hasta que el equipo de Caudal la revise.', si: 'Reportar'));
    if (si != true || !mounted) return;
    try {
      if (await f(h) && mounted) _avisar('Gracias. La revisaremos.');
    } catch (e) {
      if (mounted) _avisar(Social.error(e));
    }
  }

  /// Tocar a alguien etiquetado: su perfil, con la historia en pausa mientras tanto.
  Future<void> _abrirEtiquetado(String usuario) => _conPausa(() => abrirPerfil(context, usuario));

  Future<void> _verEtiquetados(List<PersonaBreve> etiquetas) =>
      _conPausa(() => verEtiquetados(context, etiquetas, (u) => abrirPerfil(context, u)));

  Future<void> _compartirLetra() async {
    final h = actual;
    if (h.letra.isEmpty) return;
    await _conPausa(() => compartirLetra(context,
        pista: h.pista,
        lineas: [for (final l in h.letra) l.$2],
        color: ColoresHistoria.de(h.estilo, _paleta).acento));
  }

  @override
  Widget build(BuildContext context) {
    if (sec.vacia) return const SizedBox.shrink();
    final g = sec.actualGrupo;
    final h = actual;
    final abajo = MediaQuery.paddingOf(context).bottom;
    final arriba = MediaQuery.paddingOf(context).top;
    final responder = !g.esMio && (widget.puedeResponder?.call(g) ?? false);
    final escala = 1 - (_arrastre / 1600).clamp(0.0, 0.12);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Material(
        color: Colors.black.withValues(alpha: (1 - _arrastre / 500).clamp(0.0, 1.0)),
        child: Transform.translate(
          offset: Offset(0, _arrastre),
          child: Transform.scale(
            scale: escala,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(_arrastre > 0 ? 24 : 0),
              child: Stack(fit: StackFit.expand, children: [
                // el lienzo con los gestos
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (d) {
                    if (_escribiendo) {
                      _foco.unfocus();
                      return;
                    }
                    final w = MediaQuery.sizeOf(context).width;
                    d.localPosition.dx < w * 0.3 ? anterior() : siguiente();
                  },
                  onLongPressStart: (_) {
                    _mantenido = true;
                    _pausar();
                  },
                  onLongPressEnd: (_) {
                    _mantenido = false;
                    _seguir();
                  },
                  onVerticalDragUpdate: (d) => setState(() => _arrastre = math.max(0, _arrastre + d.delta.dy)),
                  onVerticalDragEnd: (d) {
                    if (_arrastre > 110 || (d.primaryVelocity ?? 0) > 700) {
                      cerrar();
                    } else {
                      setState(() => _arrastre = 0);
                    }
                  },
                  onHorizontalDragEnd: (d) {
                    final v = d.primaryVelocity ?? 0;
                    if (v.abs() > 250) _persona(v < 0);
                  },
                  child: AnimatedBuilder(
                    animation: progreso,
                    builder: (_, _) => LienzoHistoria(
                      key: ValueKey('lienzo_${h.id}'),
                      historia: h,
                      ms: (progreso.value * h.largo.inMilliseconds).round(),
                      paleta: _paleta,
                      animar: animacionesActivas(context),
                    ),
                  ),
                ),
                // arriba: barras de progreso y quién es
                AnimatedOpacity(
                  duration: Mov.rapido,
                  opacity: _mantenido ? 0 : 1,
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(10, arriba + 8, 6, 0),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        AnimatedBuilder(
                          animation: progreso,
                          builder: (_, _) => BarrasProgreso(total: g.historias.length, actual: sec.indice, avance: progreso.value),
                        ),
                        const SizedBox(height: 10),
                        Row(children: [
                          AvatarPerfil(nombre: g.persona.visible, fotoUrl: g.persona.fotoUrl, radio: 17, marco: g.persona.marco),
                          const SizedBox(width: 9),
                          Flexible(
                            child: Text(g.titulo.isNotEmpty ? g.titulo : (g.esMio ? 'Tu historia' : g.persona.visible),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5, color: Colors.white,
                                    shadows: [Shadow(color: Colors.black54, blurRadius: 6)])),
                          ),
                          const SizedBox(width: 8),
                          Text(haceCuanto(h.creado).replaceFirst('hace ', ''),
                              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.75),
                                  shadows: const [Shadow(color: Colors.black54, blurRadius: 6)])),
                          if (cargando) ...[
                            const SizedBox(width: 10),
                            const SizedBox(
                                width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
                          ],
                          if (pausado && !_mantenido && !cargando) ...[
                            const SizedBox(width: 8),
                            const Icon(Icons.pause_rounded, size: 18, color: Colors.white),
                          ],
                          const Spacer(),
                          if (g.esMio || h.destacada)
                            PopupMenuButton<String>(
                              tooltip: 'Más opciones',
                              icon: const Icon(Icons.more_horiz_rounded, color: Colors.white),
                              onOpened: () {
                                _ocupado = true;
                                _pausar();
                              },
                              onCanceled: () {
                                _ocupado = false;
                                _seguir();
                              },
                              onSelected: (v) {
                                _ocupado = false;
                                switch (v) {
                                  case 'borrar':
                                    _borrar();
                                  case 'letra':
                                    _compartirLetra();
                                  case 'destacar':
                                    _destacar();
                                  case 'quitar':
                                    _quitarDestacada();
                                  case 'portada':
                                    _portadaDestacada();
                                  case 'reportar':
                                    _reportarDestacada();
                                  default:
                                    _seguir();
                                }
                              },
                              itemBuilder: (_) => [
                                if (g.esMio && !h.destacada)
                                  const PopupMenuItem(value: 'destacar', child: Text('Destacar en mi perfil')),
                                if (g.esMio && h.destacada && widget.destacadas?.portada != null)
                                  const PopupMenuItem(value: 'portada', child: Text('Usar de portada')),
                                if (g.esMio && h.letra.isNotEmpty)
                                  const PopupMenuItem(value: 'letra', child: Text('Compartir la letra como tarjeta')),
                                if (g.esMio && h.destacada && widget.destacadas?.quitar != null)
                                  PopupMenuItem(value: 'quitar', child: Text('Quitar de «${g.titulo}»')),
                                if (g.esMio && !h.destacada) const PopupMenuItem(value: 'borrar', child: Text('Borrar historia')),
                                if (!g.esMio && h.destacada && widget.destacadas?.reportar != null)
                                  const PopupMenuItem(value: 'reportar', child: Text('Reportar esta historia')),
                              ],
                            ),
                          IconButton(
                            tooltip: 'Cerrar',
                            icon: const Icon(Icons.close_rounded, color: Colors.white),
                            onPressed: cerrar,
                          ),
                        ]),
                      ]),
                    ),
                  ),
                ),
                // un aviso (respuesta enviada, historia borrada, un error)
                Align(
                  alignment: const Alignment(0, 0.45),
                  child: AnimatedSwitcher(
                    duration: Mov.normal,
                    child: aviso == null
                        ? const SizedBox.shrink()
                        : Container(
                            key: ValueKey(aviso),
                            margin: const EdgeInsets.symmetric(horizontal: 32),
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.72),
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Text(aviso!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                          ),
                  ),
                ),
                // abajo: responder (amigos) o «Visto por» (las mías)
                AnimatedOpacity(
                  duration: Mov.rapido,
                  opacity: _mantenido ? 0 : 1,
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(12, 0, 12, abajo + 10 + MediaQuery.viewInsetsOf(context).bottom),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        // con quién (encima del pie, lejos de la letra y de los controles)
                        if (h.etiquetas.isNotEmpty && !_escribiendo)
                          Container(
                            key: ValueKey('etiquetas_${h.id}'),
                            width: double.infinity,
                            alignment: Alignment.centerLeft,
                            padding: const EdgeInsets.only(bottom: 10),
                            child: EtiquetasSobreHistoria(
                              etiquetas: h.etiquetas,
                              alTocar: _abrirEtiquetado,
                              alVerTodas: () => _verEtiquetados(h.etiquetas),
                            ),
                          ),
                        h.destacada
                            ? _PieCancion(historia: h)
                            : g.esMio
                            ? _PieMio(historia: h, alVistas: _verVistas, likes: likes[h.id], alLikes: _verLikes, alDestacar: _destacar)
                            : responder
                                ? _PieResponder(
                                    campo: _campo,
                                    foco: _foco,
                                    nombre: g.persona.visible,
                                    escribiendo: _escribiendo,
                                    alEnviar: _responder,
                                    likes: likes[h.id],
                                    alMeGusta: _meGusta,
                                  )
                                : _PieCancion(historia: h, likes: likes[h.id], alMeGusta: _meGusta),
                      ]),
                    ),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Una barra por historia de la persona: las ya vistas llenas, la actual avanzando.
class BarrasProgreso extends StatelessWidget {
  const BarrasProgreso({super.key, required this.total, required this.actual, required this.avance});
  final int total;
  final int actual;
  final double avance;

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Historia ${actual + 1} de $total',
        child: Row(children: [
          for (var i = 0; i < total; i++)
            Expanded(
              child: Container(
                height: 3,
                margin: EdgeInsets.only(right: i == total - 1 ? 0 : 4),
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.3), borderRadius: BorderRadius.circular(2)),
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: i < actual ? 1 : (i == actual ? avance.clamp(0.0, 1.0) : 0),
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(2),
                      boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 3)],
                    ),
                  ),
                ),
              ),
            ),
        ]),
      );
}

/// Lo que suena (para quien no puede responder: un perfil público que no es su amigo).
class _PieCancion extends StatelessWidget {
  const _PieCancion({required this.historia, this.likes, this.alMeGusta});
  final Historia historia;
  final MeGustaHistoria? likes;
  final VoidCallback? alMeGusta;

  @override
  Widget build(BuildContext context) => Row(children: [
        const Icon(Icons.music_note_rounded, color: Colors.white, size: 18),
        const SizedBox(width: 6),
        Expanded(
          child: Text('${historia.cancion.titulo} · ${historia.cancion.artista}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, shadows: [Shadow(color: Colors.black54, blurRadius: 6)])),
        ),
        if (likes != null && alMeGusta != null) BotonMeGusta(activo: likes!.meGusta, alPulsar: alMeGusta!),
      ]);
}

class _PieMio extends StatelessWidget {
  const _PieMio({required this.historia, required this.alVistas, this.likes, this.alLikes, this.alDestacar});
  final Historia historia;
  final VoidCallback alVistas;
  final MeGustaHistoria? likes;
  final VoidCallback? alLikes;

  /// «Destacar»: guardarla en una destacada del perfil (beneficio de donador).
  final VoidCallback? alDestacar;

  @override
  Widget build(BuildContext context) {
    final fila = _fila();
    if (alDestacar == null) return fila;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
      Semantics(
        button: true,
        label: 'Destacar esta historia en tu perfil',
        excludeSemantics: true,
        child: Material(
          color: Colors.black.withValues(alpha: 0.35),
          shape: StadiumBorder(side: BorderSide(color: const Color(0xFFFFCF5A).withValues(alpha: 0.55))),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: alDestacar,
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 13, vertical: 8),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.bookmark_add_rounded, size: 17, color: Color(0xFFFFE08A)),
                SizedBox(width: 6),
                Text('Destacar', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
              ]),
            ),
          ),
        ),
      ),
      const SizedBox(height: 8),
      fila,
    ]);
  }

  Widget _fila() {
    final n = historia.vistas ?? 0;
    final horas = historia.horasRestantes();
    final total = likes?.total;
    return Row(children: [
      if (total != null) ...[
        Material(
          color: Colors.black.withValues(alpha: 0.35),
          shape: const StadiumBorder(),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: alLikes,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(total > 0 ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                    size: 18, color: total > 0 ? colorMeGusta : Colors.white),
                const SizedBox(width: 7),
                Text('$total', semanticsLabel: likes!.resumen,
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
              ]),
            ),
          ),
        ),
        const SizedBox(width: 8),
      ],
      Material(
        color: Colors.black.withValues(alpha: 0.35),
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: alVistas,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.visibility_rounded, size: 18, color: Colors.white),
              const SizedBox(width: 7),
              Text(n == 0 ? 'Visto por nadie aún' : (n == 1 ? 'Visto por 1' : 'Visto por $n'),
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
            ]),
          ),
        ),
      ),
      const Spacer(),
      if (horas > 0)
        Flexible(
          child: Text(horas == 1 ? 'Queda menos de 1 hora' : 'Quedan $horas h',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 12.5, fontWeight: FontWeight.w600,
                  shadows: const [Shadow(color: Colors.black54, blurRadius: 6)])),
        ),
    ]);
  }
}

class _PieResponder extends StatelessWidget {
  const _PieResponder({required this.campo, required this.foco, required this.nombre, required this.escribiendo,
      required this.alEnviar, this.likes, this.alMeGusta});
  final TextEditingController campo;
  final FocusNode foco;
  final String nombre;
  final bool escribiendo;
  final void Function(String) alEnviar;

  /// El estado del corazón (null: el servidor aún no tiene los me gusta, no se enseña).
  final MeGustaHistoria? likes;
  final VoidCallback? alMeGusta;

  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          Expanded(
            child: TextField(
              controller: campo,
              focusNode: foco,
              maxLength: PaletaHistorias.maxRespuesta,
              minLines: 1,
              maxLines: 3,
              textInputAction: TextInputAction.send,
              onSubmitted: alEnviar,
              style: const TextStyle(color: Colors.white),
              cursorColor: Colors.white,
              decoration: InputDecoration(
                counterText: '',
                hintText: 'Responder a $nombre…',
                hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.7)),
                filled: true,
                fillColor: Colors.black.withValues(alpha: 0.3),
                contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(26),
                    borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.55))),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(26),
                    borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.55))),
                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(26),
                    borderSide: const BorderSide(color: Colors.white, width: 1.5)),
              ),
            ),
          ),
          const SizedBox(width: 2),
          if (likes != null && alMeGusta != null && !escribiendo)
            BotonMeGusta(activo: likes!.meGusta, alPulsar: alMeGusta!),
          IconButton(
            tooltip: 'Enviar',
            onPressed: () => alEnviar(campo.text),
            icon: const Icon(Icons.send_rounded, color: Colors.white),
          ),
        ]),
      ]);
}

// ============================================================ me gusta (las mías)

/// A quién le gustó una historia mía.
class HojaMeGusta extends StatefulWidget {
  const HojaMeGusta({super.key, required this.cargar});
  final Future<MeGustaHistoria?> Function() cargar;

  @override
  State<HojaMeGusta> createState() => _HojaMeGustaState();
}

class _HojaMeGustaState extends State<HojaMeGusta> {
  MeGustaHistoria? _l;
  bool _cargando = true;

  @override
  void initState() {
    super.initState();
    widget.cargar().then((l) {
      if (!mounted) return;
      setState(() {
        _l = l;
        _cargando = false;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = _l;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.favorite_rounded, color: colorMeGusta),
            const SizedBox(width: 8),
            Text(l?.resumen ?? 'Me gusta', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
          ]),
          const SizedBox(height: 8),
          if (_cargando)
            const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
          else if (l == null)
            const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Text('Ahora no se pudo ver. Prueba en un momento.', style: TextStyle(color: C.texto2)))
          else
            Flexible(
              child: ListView(shrinkWrap: true, children: [
                for (final (p, _) in l.personas)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: AvatarPerfil(nombre: p.visible, fotoUrl: p.fotoUrl, radio: 20, marco: p.marco),
                    title: Text(p.visible, style: const TextStyle(fontWeight: FontWeight.w700)),
                    trailing: const Icon(Icons.favorite_rounded, size: 18, color: colorMeGusta),
                  ),
              ]),
            ),
        ]),
      ),
    );
  }
}

// ============================================================ visto por

class HojaVistoPor extends StatefulWidget {
  const HojaVistoPor({super.key, required this.cargar});
  final Future<VistasHistoria?> Function() cargar;

  @override
  State<HojaVistoPor> createState() => _HojaVistoPorState();
}

class _HojaVistoPorState extends State<HojaVistoPor> {
  VistasHistoria? _v;
  bool _cargando = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _ir();
  }

  Future<void> _ir() async {
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      final v = await widget.cargar();
      if (mounted) setState(() => _v = v ?? const VistasHistoria());
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = _v;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Center(
            child: Container(
              margin: const EdgeInsets.only(top: 10, bottom: 8),
              width: 38,
              height: 4,
              decoration: BoxDecoration(color: C.texto3, borderRadius: BorderRadius.circular(2)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
            child: Text(v?.resumen ?? 'Visto por', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
          ),
          if (_cargando)
            const Padding(padding: EdgeInsets.all(28), child: Center(child: CircularProgressIndicator()))
          else if (_error != null)
            Padding(
              padding: const EdgeInsets.all(20),
              child: Row(children: [
                Expanded(child: Text(Social.error(_error!), style: estiloSecundario)),
                TextButton(onPressed: _ir, child: const Text('Reintentar')),
              ]),
            )
          else ...[
            Flexible(
              child: ListView(shrinkWrap: true, padding: const EdgeInsets.symmetric(vertical: 4), children: [
                for (final (p, cuando) in v!.personas)
                  ListTile(
                    leading: AvatarPerfil(nombre: p.visible, fotoUrl: p.fotoUrl, radio: 20, marco: p.marco),
                    title: Text(p.visible, style: const TextStyle(fontWeight: FontWeight.w800)),
                    subtitle: Text('@${p.usuario}', style: estiloSecundario),
                    trailing: Text(haceCuanto(cuando), style: estiloDetalle),
                  ),
              ]),
            ),
            if (v.personas.isEmpty && v.total > 0)
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 4, 20, 0),
                child: Text('Ninguno de tus amigos que la vio sale con nombre.', style: estiloSecundario),
              ),
            if (v.notaSinNombre.isNotEmpty)
              Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 0), child: Text(v.notaSinNombre, style: estiloDetalle)),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: Text('Solo salen con nombre tus amigos que no escondieron sus visitas.', style: estiloDetalle),
            ),
          ],
        ]),
      ),
    );
  }
}

// ============================================================ crear

/// Crear una historia: primero se elige la canción con el buscador de siempre y luego se abre el
/// editor. Devuelve la historia publicada (o null).
Future<Historia?> crearHistoria(BuildContext context, HistoriasApi api) async {
  final p = await elegirCancion(context, titulo: 'La canción de tu historia');
  if (p == null || !context.mounted) return null;
  if (!esCancionEnLinea(p)) {
    _avisoSuelto(context, 'Elige una canción del buscador: las de tu teléfono no suenan en otros teléfonos.');
    return null;
  }
  final h = await Navigator.of(context, rootNavigator: true)
      .push<Historia>(MaterialPageRoute(builder: (_) => CrearHistoriaPagina(api: api, pista: p)));
  if (h != null && context.mounted) _avisoSuelto(context, 'Tu historia ya está arriba: dura 24 horas.');
  return h;
}

void _avisoSuelto(BuildContext context, String t) {
  try {
    Caudal.leer(context).avisar(t);
  } catch (_) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t)));
  }
}

/// Cómo se pide la letra con tiempos de una canción (se cambia en las pruebas).
typedef CargarLetra = Future<List<(int, String)>> Function(Json pista);

Future<List<(int, String)>> _letraDeCache(Json pista) async {
  try {
    final l = await LetrasCache.i.obtener(pista).timeout(const Duration(seconds: 15));
    if (l == null || l['sincronizada'] != true) return const [];
    return lineasConTiempo(l);
  } catch (_) {
    return const [];
  }
}

class CrearHistoriaPagina extends StatefulWidget {
  const CrearHistoriaPagina({
    super.key,
    required this.api,
    required this.pista,
    this.cargarLetra,
    this.sonido,
    this.conSonido = true,
    this.conPaleta = true,
    this.animar = true,
    this.cargarAmigos,
  });

  final HistoriasApi? api;
  final Json pista;
  final CargarLetra? cargarLetra;

  /// Para las pruebas: de dónde salen los amigos que se pueden etiquetar.
  final CargarAmigos? cargarAmigos;
  final SonidoHistorias? sonido;
  final bool conSonido;
  final bool conPaleta;

  /// Para las pruebas: la vista previa quieta.
  final bool animar;

  @override
  State<CrearHistoriaPagina> createState() => CrearHistoriaPaginaState();
}

class CrearHistoriaPaginaState extends State<CrearHistoriaPagina> with SingleTickerProviderStateMixin {
  late Json pista = widget.pista;
  List<(int, String)> lineas = const [];
  bool buscandoLetra = true;
  int inicio = 0;
  bool _tocado = false;

  /// Cuántos segundos dura la historia (5, 10, 15, 30 o 60, como en Instagram).
  int largo = PaletaHistorias.largo.inSeconds;
  String estilo = 'portada';
  final texto = TextEditingController();

  /// Amigos etiquetados (se mandan al publicar).
  List<PersonaBreve> etiquetas = const [];
  bool publicando = false;
  String? error;
  bool escuchando = false;
  PaletaPortada? _paleta;
  SonidoHistorias? _sonido;
  Timer? _reescuchar;

  /// Vuelve a empezar el tramo al acabar mientras se escucha (suena en bucle, como en Instagram).
  Timer? _bucle;
  late final AnimationController _previa =
      AnimationController(vsync: this, duration: PaletaHistorias.largo);

  int get duracion => segundosDe(pista['duracion']);

  Duration get _largo => Duration(seconds: largo);

  /// Hasta dónde puede empezar el fragmento.
  int get maxInicio {
    final d = duracion;
    final tope = d > 0 ? d - largo : PaletaHistorias.maxInicio;
    return tope.clamp(0, PaletaHistorias.maxInicio);
  }

  /// Las duraciones que caben en la canción (una de 20 s no da para 30 ni 60).
  List<int> get largosPosibles {
    final d = duracion;
    final l = [for (final x in PaletaHistorias.largos) if (d <= 0 || x <= d) x];
    return l.isEmpty ? [PaletaHistorias.largos.first] : l;
  }

  void ponerLargo(int s) {
    if (s == largo) return;
    setState(() {
      largo = s;
      inicio = inicio.clamp(0, maxInicio);
    });
    _previa.duration = _largo;
    _reiniciarPrevia();
    if (escuchando) unawaited(_escucharDeNuevo());
  }

  /// Toca una línea de la letra: el fragmento empieza justo ahí y suena.
  Future<void> elegirLinea(int ms) async {
    ponerInicio(ms ~/ 1000);
    _reescuchar?.cancel();
    if (!escuchando) {
      await alternarEscuchar();
    } else {
      await _escucharDeNuevo();
    }
  }

  CancionFav get cancion => CancionFav.dePista(pista);

  /// La historia tal como quedaría (para la vista previa).
  Historia get borrador => Historia(
        id: 0,
        cancion: cancion,
        inicio: inicio,
        largo: _largo,
        texto: PaletaHistorias.limpiarTexto(texto.text),
        // sin selector de emojis: se escriben con el teclado dentro del texto
        estilo: estilo,
        letra: letraDelTramo(lineas, inicio, largo: _largo),
        esMia: true,
        vista: true,
        etiquetas: etiquetas,
      );

  @override
  void initState() {
    super.initState();
    if (widget.animar) _previa.repeat();
    texto.addListener(() => setState(() {}));
    // las tipografías de los diseños nuevos, para que las miniaturas salgan ya con ellas
    unawaited(cargarFuentesDisenos().then((_) {
      if (mounted) setState(() {});
    }));
    _prepararCancion();
  }

  @override
  void dispose() {
    _reescuchar?.cancel();
    _bucle?.cancel();
    _previa.dispose();
    texto.dispose();
    unawaited(_sonido?.cerrar());
    super.dispose();
  }

  Future<void> _prepararCancion() async {
    final p = pista;
    setState(() {
      buscandoLetra = true;
      lineas = const [];
      if (!largosPosibles.contains(largo)) largo = largosPosibles.last;
      if (!_tocado) inicio = inicioSugerido(duracion, const [], largo: largo);
      _paleta = widget.conPaleta ? paletaEnCache(cancion.miniatura) : null;
    });
    if (widget.conPaleta && _paleta == null) {
      unawaited(_paletaSegura(cancion.miniatura).then((x) {
        if (mounted && identical(p, pista) && x != null) setState(() => _paleta = x);
      }));
    }
    final l = await (widget.cargarLetra ?? _letraDeCache)(p);
    if (!mounted || !identical(p, pista)) return;
    setState(() {
      lineas = l;
      buscandoLetra = false;
      if (!_tocado) inicio = inicioSugerido(duracion, l, largo: largo);
    });
  }

  Future<void> _cambiarCancion() async {
    final p = await elegirCancion(context, titulo: 'La canción de tu historia');
    if (p == null || !mounted) return;
    if (!esCancionEnLinea(p)) {
      setState(() => error = 'Elige una canción del buscador: las de tu teléfono no suenan en otros teléfonos.');
      return;
    }
    setState(() {
      pista = p;
      _tocado = false;
      error = null;
    });
    await _prepararCancion();
    if (escuchando) _escucharDeNuevo();
  }

  void ponerInicio(int s) {
    final n = s.clamp(0, maxInicio);
    if (n == inicio) return;
    setState(() {
      inicio = n;
      _tocado = true;
    });
    _reiniciarPrevia();
    if (escuchando) {
      // mientras se arrastra, el tramo vuelve a sonar desde su nuevo inicio en cuanto el dedo se para
      _reescuchar?.cancel();
      _reescuchar = Timer(const Duration(milliseconds: 280), _escucharDeNuevo);
    }
  }

  void _reiniciarPrevia() {
    if (!widget.animar) return;
    _previa
      ..value = 0
      ..repeat();
  }

  /// El dedo toca la tira: si no sonaba, empieza a sonar el tramo.
  Future<void> _alEmpezarTira() async {
    if (!escuchando) await alternarEscuchar();
  }

  /// El dedo se suelta: suena ya desde el inicio elegido.
  void _alSoltarTira() {
    _reescuchar?.cancel();
    if (escuchando) unawaited(_escucharDeNuevo());
  }

  Future<void> _escucharDeNuevo() async {
    _bucle?.cancel();
    final s = _sonido;
    if (s == null || !escuchando) return;
    s.soltar();
    final ok = await s.sonar(borrador);
    if (!mounted || !escuchando) return;
    if (ok) {
      _reiniciarPrevia();
      _bucle = Timer(_largo, _escucharDeNuevo);
    }
  }

  Future<void> alternarEscuchar() async {
    if (escuchando) {
      _bucle?.cancel();
      _reescuchar?.cancel();
      setState(() => escuchando = false);
      await _sonido?.pausar();
      return;
    }
    if (!widget.conSonido) {
      setState(() => escuchando = true);
      return;
    }
    try {
      _sonido ??= widget.sonido ?? SonidoHistorias(controlDeHistorias(Caudal.leer(context).reproductor));
    } catch (_) {
      return;
    }
    await _sonido!.abrir();
    setState(() => escuchando = true);
    await _escucharDeNuevo();
  }

  /// ¿Eligió un diseño exclusivo sin tener beneficios? (se ve en la vista previa, pero no se publica)
  bool get exclusivoBloqueado => DisenosHistoria.esExclusivo(estilo) && !Premium.i.activo;

  Future<void> publicar() async {
    final api = widget.api;
    if (api == null || publicando) return;
    if (exclusivoBloqueado) {
      setState(() => error = 'Ese diseño es exclusivo de donadores. Elige otro o dona para usarlo.');
      return;
    }
    final b = borrador;
    setState(() {
      publicando = true;
      error = null;
    });
    try {
      final h = await api.publicar(
          cancion: b.cancion, inicio: b.inicio, texto: b.texto, emoji: null, estilo: b.estilo, letra: b.letra,
          etiquetas: [for (final p in etiquetas) p.usuario], largo: largo);
      if (!mounted) return;
      escuchando = false;
      _bucle?.cancel();
      _reescuchar?.cancel();
      await _sonido?.cerrar();
      if (mounted) Navigator.of(context).pop(h);
    } catch (e) {
      if (mounted) setState(() => error = Social.error(e));
    } finally {
      if (mounted) setState(() => publicando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final b = borrador;
    final colores = ColoresHistoria.de(estilo, _paleta);
    final ancho = MediaQuery.sizeOf(context).width;
    final anchoPrevia = math.min(ancho * 0.62, 280.0);
    final abajo = MediaQuery.paddingOf(context).bottom;
    final tinte = colores.fondo.first;
    return Scaffold(
      backgroundColor: C.fondo,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        title: const Text('Nueva historia', style: TextStyle(fontWeight: FontWeight.w900)),
      ),
      body: Stack(children: [
        // el fondo toma el color de la historia (cambia suave al elegir otros colores)
        Positioned.fill(
          child: AnimatedContainer(
            duration: Mov.normal,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color.lerp(C.fondo, tinte, 0.55)!, Color.lerp(C.fondo, colores.acento, 0.12)!, C.fondo],
                stops: const [0, 0.45, 0.9],
              ),
            ),
          ),
        ),
        ListView(
          padding: EdgeInsets.fromLTRB(
              Esp.lado, MediaQuery.paddingOf(context).top + kToolbarHeight + 6, Esp.lado,
              130 + BarraTramo.altoTotal + SelectorLargo.alto + 8 + abajo),
          children: [
            // vista previa en vivo (un toque la escucha)
            Center(
              child: Semantics(
                label: 'Vista previa de tu historia',
                button: true,
                child: GestureDetector(
                  onTap: alternarEscuchar,
                  child: Container(
                    width: anchoPrevia,
                    height: anchoPrevia * 16 / 9,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(26),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                      boxShadow: [
                        BoxShadow(color: colores.acento.withValues(alpha: 0.38), blurRadius: 40, spreadRadius: 2),
                        BoxShadow(color: Colors.black.withValues(alpha: 0.4), blurRadius: 24, offset: const Offset(0, 12)),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(fit: StackFit.expand, children: [
                      AnimatedBuilder(
                        animation: _previa,
                        builder: (_, _) => LienzoHistoria(
                          historia: b,
                          ms: (_previa.value * largo * 1000).round(),
                          paleta: _paleta,
                          animar: widget.animar && animacionesActivas(context),
                        ),
                      ),
                      Positioned(
                        top: 10,
                        left: 10,
                        right: 10,
                        child: AnimatedBuilder(
                          animation: _previa,
                          builder: (_, _) => BarrasProgreso(total: 1, actual: 0, avance: _previa.value),
                        ),
                      ),
                      if (DisenosHistoria.esExclusivo(estilo))
                        Positioned(
                          top: 22,
                          right: 10,
                          child: _SelloExclusivo(bloqueado: exclusivoBloqueado),
                        ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 12,
                        child: Center(
                          child: AnimatedContainer(
                            duration: Mov.rapido,
                            margin: const EdgeInsets.symmetric(horizontal: 12),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: escuchando ? 0.55 : 0.4),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Row(mainAxisSize: MainAxisSize.min, children: [
                              Icon(escuchando ? Icons.volume_up_rounded : Icons.play_arrow_rounded, size: 17, color: Colors.white),
                              const SizedBox(width: 5),
                              Flexible(
                                child: Text(escuchando ? 'Sonando' : 'Toca para oír',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800)),
                              ),
                            ]),
                          ),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
            // la canción
            Pulsable(
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: _cambiarCancion,
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: C.superficie.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: colores.acento.withValues(alpha: 0.35)),
                  ),
                  child: Row(children: [
                    Portada(url: cancion.miniatura, lado: 50, radio: 12),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(cancion.titulo, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800)),
                        Text(cancion.artista, maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
                      ]),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(color: colores.acento.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(12)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.swap_horiz_rounded, size: 16, color: colores.acento),
                        const SizedBox(width: 4),
                        Text('Cambiar', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: colores.acento)),
                      ]),
                    ),
                  ]),
                ),
              ),
            ),
            // elegir el tramo por la letra, como en Instagram: tocar una línea y empieza ahí
            if (lineas.isNotEmpty) ...[
              const SizedBox(height: 14),
              ElegirPorLetra(
                key: const ValueKey('elegir_por_letra'),
                lineas: lineas,
                inicio: inicio,
                largo: largo,
                maxInicio: maxInicio,
                color: colores.acento,
                alElegir: elegirLinea,
              ),
            ],
            // sin letra con tiempos: se avisa una vez, sin más controles (el tramo se elige en la tira de abajo)
            if (!buscandoLetra && lineas.isEmpty)
              const Padding(
                padding: EdgeInsets.fromLTRB(4, 10, 4, 0),
                child: Text(
                    'Esta canción no tiene letra con tiempos: tu historia se verá con la carátula, tu texto y unas barras que bailan.',
                    style: estiloDetalle),
              ),
            const SizedBox(height: 14),
            // el texto (los emojis, si se quieren, se escriben con el teclado)
            _TarjetaCreador(
              icono: Icons.edit_rounded,
              titulo: 'Tu texto',
              color: colores.acento,
              children: [
                TextField(
                  controller: texto,
                  maxLength: PaletaHistorias.maxTexto,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    hintText: 'Escribe algo (si quieres)',
                    filled: true,
                    fillColor: C.superficie2,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            // etiquetar amigos
            _TarjetaCreador(
              icono: Icons.person_add_alt_1_rounded,
              titulo: 'Con quién',
              color: colores.acento,
              children: [
                const Text('Etiqueta a tus amigos: les llegará un aviso y saldrán en tu historia.', style: estiloDetalle),
                const SizedBox(height: 10),
                EditorEtiquetas(
                  etiquetas: etiquetas,
                  tope: Etiquetas.maxHistoria,
                  color: colores.acento,
                  cargar: widget.cargarAmigos,
                  activo: !publicando,
                  alCambiar: (l) => setState(() => etiquetas = l),
                ),
              ],
            ),
            const SizedBox(height: 14),
            // el diseño: la historia de verdad en pequeño con cada uno
            _TarjetaCreador(
              icono: Icons.auto_awesome_rounded,
              titulo: 'Diseño',
              color: colores.acento,
              extra: Text(ColoresHistoria.nombre(estilo), style: TextStyle(fontWeight: FontWeight.w800, color: colores.acento)),
              children: [
                _SelectorExclusivosHistoria(
                  historia: b,
                  paleta: _paleta,
                  elegido: estilo,
                  desbloqueado: Premium.i.activo,
                  alElegir: (e) => setState(() {
                    estilo = e;
                    error = null;
                  }),
                ),
                if (exclusivoBloqueado)
                  Container(
                    key: const ValueKey('invitacion_exclusivo'),
                    margin: const EdgeInsets.only(top: 4, bottom: 10),
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFCF5A).withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFFFCF5A).withValues(alpha: 0.35)),
                    ),
                    child: Column(children: [
                      Text('«${DisenosHistoria.nombre(estilo)}» es de donadores. Así se vería tu historia; '
                          'para compartirla con este diseño, dona o canjea un código de prueba.',
                          textAlign: TextAlign.center, style: estiloDetalle),
                      const AvisoDonar(),
                    ]),
                  ),
                const SizedBox(height: 6),
                _SelectorDisenoHistoria(
                  historia: b,
                  paleta: _paleta,
                  elegido: estilo,
                  alElegir: (e) => setState(() {
                    estilo = e;
                    error = null;
                  }),
                ),
              ],
            ),
            if (error != null)
              Container(
                margin: const EdgeInsets.only(top: 12),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: C.error.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(14)),
                child: Row(children: [
                  const Icon(Icons.error_outline_rounded, color: C.error, size: 20),
                  const SizedBox(width: 8),
                  Expanded(child: Text(error!, style: const TextStyle(color: C.error, fontWeight: FontWeight.w700))),
                ]),
              ),
            const SizedBox(height: 16),
            const Text('Dura 24 horas. La ven tus amigos y, si tu perfil es público, cualquiera con Caudal. '
                'No se sube ningún video: cada teléfono la reproduce en vivo.', style: estiloDetalle, textAlign: TextAlign.center),
          ],
        ),
        // abajo, siempre a mano: la tira del fragmento (como en Instagram) y el botón de compartir
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Container(
            padding: EdgeInsets.fromLTRB(Esp.lado, 18, Esp.lado, 12 + abajo),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [C.fondo.withValues(alpha: 0), C.fondo, C.fondo],
                stops: const [0, 0.14, 1],
              ),
            ),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              SelectorLargo(
                key: const ValueKey('selector_largo'),
                opciones: largosPosibles,
                elegido: largo,
                color: colores.acento,
                alElegir: ponerLargo,
              ),
              const SizedBox(height: 8),
              BarraTramo(
                key: const ValueKey('tira_fragmento'),
                duracion: duracion > 0 ? duracion : maxInicio + largo,
                inicio: inicio,
                largo: largo,
                maxInicio: maxInicio,
                lineas: lineas,
                color: colores.acento,
                semilla: cancion.videoId,
                alCambiar: ponerInicio,
                alEmpezar: _alEmpezarTira,
                alSoltar: _alSoltarTira,
              ),
              const SizedBox(height: 12),
              _BotonCompartirHistoria(
                colores: colores,
                publicando: publicando,
                alPulsar: publicando || widget.api == null || exclusivoBloqueado ? null : publicar,
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// «Exclusivo de donadores» sobre la vista previa (con candado si aún no se puede usar).
class _SelloExclusivo extends StatelessWidget {
  const _SelloExclusivo({required this.bloqueado});
  final bool bloqueado;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0xFFFFCF5A).withValues(alpha: 0.7)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(bloqueado ? Icons.lock_rounded : Icons.workspace_premium_rounded, size: 13, color: const Color(0xFFFFE08A)),
          const SizedBox(width: 5),
          Text(bloqueado ? 'Vista previa' : 'Donador',
              style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800)),
        ]),
      );
}

/// Una sección del creador: tarjeta translúcida con su icono y su título.
class _TarjetaCreador extends StatelessWidget {
  const _TarjetaCreador({required this.icono, required this.titulo, required this.color, required this.children, this.extra});
  final IconData icono;
  final String titulo;
  final Color color;
  final List<Widget> children;
  final Widget? extra;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        decoration: BoxDecoration(
          color: C.superficie.withValues(alpha: 0.82),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: C.borde),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(color: color.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(10)),
              child: Icon(icono, size: 17, color: color),
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(titulo, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900))),
            ?extra,
          ]),
          const SizedBox(height: 10),
          ...children,
        ]),
      );
}

/// El botón grande de compartir, con el degradado de la historia.
class _BotonCompartirHistoria extends StatelessWidget {
  const _BotonCompartirHistoria({required this.colores, required this.publicando, required this.alPulsar});
  final ColoresHistoria colores;
  final bool publicando;
  final VoidCallback? alPulsar;

  @override
  Widget build(BuildContext context) {
    final activo = alPulsar != null;
    return Semantics(
      button: true,
      enabled: activo,
      child: AnimatedOpacity(
        duration: Mov.rapido,
        opacity: activo || publicando ? 1 : 0.5,
        child: Material(
          color: Colors.transparent,
          child: Ink(
            height: 54,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(27),
              gradient: const LinearGradient(colors: [Color(0xFFFF7A45), Color(0xFFFF4FA3), Color(0xFF7C5CFF)]),
              boxShadow: [BoxShadow(color: const Color(0xFFFF4FA3).withValues(alpha: 0.4), blurRadius: 20, offset: const Offset(0, 6))],
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(27),
              onTap: alPulsar,
              child: Center(
                child: publicando
                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                    : const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.send_rounded, color: Colors.white, size: 20),
                        SizedBox(width: 10),
                        Text('Compartir', style: TextStyle(color: Colors.white, fontSize: 16.5, fontWeight: FontWeight.w900)),
                        SizedBox(width: 8),
                        Text('· 24 h', style: TextStyle(color: Colors.white70, fontSize: 14, fontWeight: FontWeight.w700)),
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

String _tiempo(int s) => '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';

/// La tira del fragmento, como en Instagram: las barras de la canción pasan por debajo de un recuadro
/// fijo de 15 s y se arrastran con el dedo (toda la tira es zona táctil, más alta que 48 px). Encima del
/// recuadro, el segundo en que empieza. Sin botones: el tramo suena en bucle mientras se elige.
/// Con el teclado también: flechas = 1 s.
///
/// Las barras no son el audio de verdad (no se descarga la canción para dibujarla): salen de la propia
/// canción (siempre las mismas para ella) y suben donde se canta, para orientarse con la letra.
/// «5 s · 10 s · 15 s · 30 s · 60 s»: cuánto dura la historia, como en Instagram.
class SelectorLargo extends StatelessWidget {
  const SelectorLargo({super.key, required this.opciones, required this.elegido, required this.color, required this.alElegir});
  final List<int> opciones;
  final int elegido;
  final Color color;
  final void Function(int) alElegir;

  static const alto = 36.0;

  @override
  Widget build(BuildContext context) {
    final tinta = color.computeLuminance() > 0.45 ? const Color(0xFF111111) : Colors.white;
    return SizedBox(
      height: alto,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(color: C.superficie2.withValues(alpha: 0.9), borderRadius: BorderRadius.circular(999)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            for (final s in opciones)
              Semantics(
                button: true,
                selected: s == elegido,
                label: 'Que dure $s segundos',
                excludeSemantics: true,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    Haptico.seleccion();
                    alElegir(s);
                  },
                  child: AnimatedContainer(
                    duration: Mov.rapido,
                    curve: Curves.easeOutCubic,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: s == elegido ? color : Colors.transparent,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text('$s s',
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: s == elegido ? tinta : C.texto2,
                            fontFeatures: const [FontFeature.tabularFigures()])),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// Elegir el tramo por la letra (como en Instagram): las líneas en fila; tocar una hace que la
/// historia empiece justo ahí. Las que entran en el tramo elegido salen resaltadas.
class ElegirPorLetra extends StatefulWidget {
  const ElegirPorLetra({
    super.key,
    required this.lineas,
    required this.inicio,
    required this.largo,
    required this.maxInicio,
    required this.color,
    required this.alElegir,
  });
  final List<(int, String)> lineas;
  final int inicio;
  final int largo;
  final int maxInicio;
  final Color color;
  final Future<void> Function(int ms) alElegir;

  @override
  State<ElegirPorLetra> createState() => _ElegirPorLetraState();
}

class _ElegirPorLetraState extends State<ElegirPorLetra> {
  final _scroll = ScrollController();
  int _ultimaVisible = -1;
  static const _ancho = 196.0;

  List<(int, String)> get _lineas => [
        for (final l in widget.lineas)
          if (l.$2.trim().isNotEmpty && l.$1 ~/ 1000 <= widget.maxInicio) l
      ];

  int _primeraDelTramo(List<(int, String)> ls) {
    final desde = widget.inicio * 1000;
    var i = 0;
    for (var k = 0; k < ls.length; k++) {
      if (ls[k].$1 <= desde + 999) i = k;
    }
    return i;
  }

  @override
  void didUpdateWidget(ElegirPorLetra old) {
    super.didUpdateWidget(old);
    if (old.inicio != widget.inicio) WidgetsBinding.instance.addPostFrameCallback((_) => _mostrarActual());
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _mostrarActual());
  }

  /// Lleva la fila a la línea donde empieza el tramo (al arrastrar la tira también se mueve).
  void _mostrarActual() {
    if (!mounted) return;
    final i = _primeraDelTramo(_lineas);
    if (i == _ultimaVisible) return;
    _ultimaVisible = i;
    // solo la fila (ensureVisible movería también la página)
    if (!_scroll.hasClients) return;
    final destino = (i * (_ancho + 8) - 16).clamp(0.0, _scroll.position.maxScrollExtent);
    unawaited(_scroll.animateTo(destino, duration: Mov.normal, curve: Curves.easeOutCubic));
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ls = _lineas;
    final desde = widget.inicio * 1000;
    final hasta = desde + widget.largo * 1000;
    final primera = _primeraDelTramo(ls);
    final tinta = widget.color.computeLuminance() > 0.45 ? const Color(0xFF111111) : Colors.white;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 8),
        child: Row(children: [
          Icon(Icons.lyrics_rounded, size: 16, color: widget.color),
          const SizedBox(width: 6),
          const Expanded(
            child: Text('Toca una línea para empezar ahí',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: C.texto2)),
          ),
        ]),
      ),
      SizedBox(
        height: 72,
        child: ListView.separated(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          itemCount: ls.length,
          separatorBuilder: (_, _) => const SizedBox(width: 8),
          itemBuilder: (context, i) {
            final l = ls[i];
            final empieza = i == primera;
            final dentro = !empieza && l.$1 > desde && l.$1 < hasta;
            return Semantics(
              button: true,
              selected: empieza,
              label: 'Empezar en ${_tiempo(l.$1 ~/ 1000)}: ${l.$2}',
              excludeSemantics: true,
              child: GestureDetector(
                onTap: () {
                  Haptico.seleccion();
                  widget.alElegir(l.$1);
                },
                child: AnimatedContainer(
                  duration: Mov.rapido,
                  width: _ancho,
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                  decoration: BoxDecoration(
                    color: empieza
                        ? widget.color
                        : dentro
                            ? widget.color.withValues(alpha: 0.2)
                            : C.superficie2,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                        color: empieza ? Colors.transparent : widget.color.withValues(alpha: dentro ? 0.45 : 0.18)),
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                    Text(_tiempo(l.$1 ~/ 1000),
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: empieza ? tinta.withValues(alpha: 0.75) : C.texto3,
                            fontFeatures: const [FontFeature.tabularFigures()])),
                    const SizedBox(height: 2),
                    Text(l.$2,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 13,
                            height: 1.2,
                            fontWeight: FontWeight.w700,
                            color: empieza ? tinta : C.texto)),
                  ]),
                ),
              ),
            );
          },
        ),
      ),
    ]);
  }
}

class BarraTramo extends StatefulWidget {
  const BarraTramo({
    super.key,
    required this.duracion,
    required this.inicio,
    required this.maxInicio,
    required this.lineas,
    required this.color,
    required this.alCambiar,
    this.alEmpezar,
    this.alSoltar,
    this.semilla = '',
    this.largo = 15,
  });

  /// Cuántos segundos abarca el recuadro (lo que dura la historia).
  final int largo;

  /// Lo que dura la canción, en segundos.
  final int duracion;
  final int inicio;
  final int maxInicio;
  final List<(int, String)> lineas;
  final Color color;
  final void Function(int) alCambiar;

  /// El dedo toca la tira (para que empiece a sonar) y se suelta (para que suene desde el nuevo inicio).
  final VoidCallback? alEmpezar;
  final VoidCallback? alSoltar;

  /// Para que las barras de cada canción salgan siempre iguales.
  final String semilla;

  static const altoTira = 56.0;
  static const altoTiempo = 24.0;
  static const altoTotal = altoTira + altoTiempo;

  /// Cuántos píxeles mide un segundo: el recuadro ocupa algo menos de la mitad de la tira (para 5 s
  /// algo menos, para 60 s algo más) y dentro caben los segundos que dura la historia.
  static double pixelesPorSegundo(double ancho, [int largo = 15]) {
    final ventana = math.min(ancho * 0.42, 170.0) * (largo <= 5 ? 0.7 : largo >= 60 ? 1.45 : largo >= 30 ? 1.2 : 1.0);
    return math.min(ventana, ancho - 48) / largo;
  }

  @override
  State<BarraTramo> createState() => _BarraTramoState();
}

class _BarraTramoState extends State<BarraTramo> {
  /// Mientras se arrastra: el inicio con decimales (la tira se mueve suave, no a saltos de 1 s).
  double? _arrastre;
  late List<double> _alturas = _calcularAlturas();

  /// Cada barra es medio segundo.
  static const _paso = 0.5;

  @override
  void didUpdateWidget(BarraTramo old) {
    super.didUpdateWidget(old);
    if (old.semilla != widget.semilla || old.duracion != widget.duracion || !identical(old.lineas, widget.lineas)) {
      _alturas = _calcularAlturas();
    }
  }

  List<double> _calcularAlturas() {
    final total = math.max(widget.duracion, widget.largo + 1);
    final n = (total / _paso).ceil();
    final azar = math.Random(widget.semilla.codeUnits.fold<int>(17, (a, b) => (a * 31 + b) & 0x7FFFFFFF));
    // dónde se canta: las barras suben ahí
    final cantado = List<bool>.filled(n, false);
    final ls = widget.lineas;
    for (var i = 0; i < ls.length; i++) {
      final ini = ls[i].$1 / 1000;
      final fin = i + 1 < ls.length ? math.min(ls[i + 1].$1 / 1000, ini + 8) : ini + 5;
      for (var b = (ini / _paso).floor(); b < math.min(n, (fin / _paso).ceil()); b++) {
        if (b >= 0) cantado[b] = true;
      }
    }
    final alturas = <double>[];
    var previa = 0.4;
    for (var i = 0; i < n; i++) {
      final base = ls.isEmpty ? 0.35 + 0.4 * azar.nextDouble() : (cantado[i] ? 0.5 + 0.45 * azar.nextDouble() : 0.18 + 0.3 * azar.nextDouble());
      previa = previa * 0.35 + base * 0.65;
      // los primeros y los últimos segundos, más bajos (entra y se va la canción)
      final t = i * _paso;
      final borde = math.min(1.0, math.min(t / 4, (total - t) / 4).clamp(0.25, 1.0));
      alturas.add((previa * borde).clamp(0.12, 1.0));
    }
    return alturas;
  }

  void _mover(double dx, double pps) {
    final a = ((_arrastre ?? widget.inicio.toDouble()) - dx / pps).clamp(0.0, widget.maxInicio.toDouble());
    setState(() => _arrastre = a);
    final s = a.round();
    if (s != widget.inicio) widget.alCambiar(s);
  }

  void _soltar() {
    if (_arrastre == null) return;
    setState(() => _arrastre = null);
    widget.alSoltar?.call();
  }

  @override
  Widget build(BuildContext context) {
    final inicio = widget.inicio;
    final maxInicio = widget.maxInicio;
    return LayoutBuilder(builder: (context, caja) {
      final ancho = caja.maxWidth;
      final pps = BarraTramo.pixelesPorSegundo(ancho, widget.largo);
      return Semantics(
        slider: true,
        label: 'Inicio del fragmento. Arrastra para elegir los ${widget.largo} segundos',
        value: _tiempo(inicio),
        increasedValue: _tiempo(math.min(maxInicio, inicio + 1)),
        decreasedValue: _tiempo(math.max(0, inicio - 1)),
        onIncrease: () => widget.alCambiar(inicio + 1),
        onDecrease: () => widget.alCambiar(inicio - 1),
        child: Focus(
          onKeyEvent: (_, e) {
            if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
            if (e.logicalKey == LogicalKeyboardKey.arrowRight) {
              widget.alCambiar(inicio + 1);
              return KeyEventResult.handled;
            }
            if (e.logicalKey == LogicalKeyboardKey.arrowLeft) {
              widget.alCambiar(inicio - 1);
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            dragStartBehavior: DragStartBehavior.down,
            onHorizontalDragDown: (_) => widget.alEmpezar?.call(),
            onHorizontalDragStart: (_) => setState(() => _arrastre = inicio.toDouble()),
            // la tira va con el dedo: hacia la izquierda avanza la canción
            onHorizontalDragUpdate: (d) => _mover(d.delta.dx, pps),
            onHorizontalDragEnd: (_) => _soltar(),
            onHorizontalDragCancel: _soltar,
            child: SizedBox(
              height: BarraTramo.altoTotal,
              width: double.infinity,
              child: Column(children: [
                SizedBox(
                  height: BarraTramo.altoTiempo,
                  child: Center(
                    child: Text('${_tiempo(inicio)} – ${_tiempo(math.min(inicio + widget.largo, math.max(widget.duracion, inicio + widget.largo)))}',
                        style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: C.texto,
                            fontFeatures: [FontFeature.tabularFigures()])),
                  ),
                ),
                SizedBox(
                  height: BarraTramo.altoTira,
                  width: double.infinity,
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: _PintorTira(
                        alturas: _alturas,
                        paso: _paso,
                        inicio: _arrastre ?? inicio.toDouble(),
                        pps: pps,
                        largo: widget.largo,
                        color: widget.color,
                        activa: _arrastre != null,
                      ),
                    ),
                  ),
                ),
              ]),
            ),
          ),
        ),
      );
    });
  }
}

class _PintorTira extends CustomPainter {
  _PintorTira({required this.alturas, required this.paso, required this.inicio, required this.pps, required this.color,
      required this.activa, this.largo = 15});
  final int largo;
  final List<double> alturas;
  final double paso;
  final double inicio;
  final double pps;
  final Color color;
  final bool activa;

  @override
  void paint(Canvas canvas, Size size) {
    final anchoVentana = largo * pps;
    final x0 = (size.width - anchoVentana) / 2;
    final ventana = Rect.fromLTWH(x0, 2, anchoVentana, size.height - 4);
    final medio = size.height / 2;
    final altoMax = size.height - 18;
    final anchoBarra = math.max(2.0, paso * pps * 0.58);
    final fuera = Paint()..color = C.texto.withValues(alpha: 0.28);
    final dentro = Paint()..color = C.texto;
    // las barras que caben en pantalla (desde el segundo que queda en el borde izquierdo)
    final desde = math.max(0, ((inicio - x0 / pps) / paso).floor() - 1);
    final hasta = math.min(alturas.length, ((inicio + (size.width - x0) / pps) / paso).ceil() + 1);
    for (var i = desde; i < hasta; i++) {
      final x = x0 + (i * paso - inicio) * pps;
      final h = alturas[i] * altoMax;
      final r = RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(x + anchoBarra / 2, medio), width: anchoBarra, height: h), Radius.circular(anchoBarra / 2));
      final centro = x + anchoBarra / 2;
      canvas.drawRRect(r, centro >= ventana.left && centro <= ventana.right ? dentro : fuera);
    }
    // el recuadro de 15 s: un velo del color de la historia y un borde claro
    final rr = RRect.fromRectAndRadius(ventana, const Radius.circular(12));
    canvas.drawRRect(rr, Paint()..color = color.withValues(alpha: activa ? 0.22 : 0.14));
    canvas.drawRRect(rr, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..color = C.texto.withValues(alpha: 0.95));
    // los bordes de la tira se desvanecen
    for (final izquierda in [true, false]) {
      final franja = Rect.fromLTWH(izquierda ? 0 : size.width - 28, 0, 28, size.height);
      canvas.drawRect(
          franja,
          Paint()
            ..shader = LinearGradient(
              begin: izquierda ? Alignment.centerLeft : Alignment.centerRight,
              end: izquierda ? Alignment.centerRight : Alignment.centerLeft,
              colors: [C.fondo, C.fondo.withValues(alpha: 0)],
            ).createShader(franja));
    }
  }

  @override
  bool shouldRepaint(_PintorTira old) =>
      old.inicio != inicio || old.pps != pps || old.largo != largo || old.color != color || old.activa != activa ||
      !identical(old.alturas, alturas);
}

// ============================================================ la respuesta en el chat

/// La tarjeta de una respuesta a una historia, en el chat: «Respondió a tu historia» con la canción.
/// Tocarla suena la canción desde el tramo de la historia.
class RespuestaHistoriaEnChat extends StatelessWidget {
  const RespuestaHistoriaEnChat(
      {super.key, required this.pista, required this.mio, this.alTocar, this.alMantener, this.deNota = false});
  final Json pista;
  final bool mio;
  final VoidCallback? alTocar;
  final VoidCallback? alMantener;

  /// La misma tarjeta para una respuesta a una nota («Respondió a tu nota»).
  final bool deNota;

  @override
  Widget build(BuildContext context) {
    final color = mio ? C.acentoTexto : C.texto;
    final texto = deNota ? RespuestaNota.texto(pista) : RespuestaHistoria.texto(pista);
    final que = deNota ? 'nota' : 'historia';
    return GestureDetector(
      onTap: alTocar,
      onLongPress: alMantener,
      child: SizedBox(
        width: 250,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.reply_rounded, size: 15, color: color.withValues(alpha: 0.75)),
            const SizedBox(width: 4),
            Flexible(
              child: Text(mio ? 'Respondiste a su $que' : 'Respondió a tu $que',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: color.withValues(alpha: 0.75))),
            ),
          ]),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.only(left: 10),
            decoration: BoxDecoration(border: Border(left: BorderSide(color: color.withValues(alpha: 0.5), width: 3))),
            child: Row(children: [
              Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFFF4FA3), width: 2),
                ),
                child: Portada(url: '${pista['miniatura'] ?? ''}', lado: 46, radio: 8),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${pista['titulo'] ?? ''}',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w800, color: color)),
                  Text(texto.isNotEmpty ? '«$texto»' : '${pista['artista'] ?? ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, color: color.withValues(alpha: 0.75))),
                ]),
              ),
              Icon(Icons.play_circle_fill_rounded, size: 28, color: mio ? C.acentoTexto : C.acento),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Para la fila de notas: la persona con sus historias abiertas en el visor.
Future<List<GrupoHistorias>?> verHistoriasDeFila(BuildContext context, HistoriasApi api, List<GrupoHistorias> grupos, int grupo) =>
    abrirHistorias(context, grupos: grupos, api: api, grupo: grupo, puedeResponder: (g) => !g.esMio);
