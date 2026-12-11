// Lo que se ve de los beneficios de donador fuera de su pantalla:
//  - [InsigniaDonador]: «Donador #12» o «Fundador», con un brillo que la recorre cada pocos segundos;
//  - [MiniInsigniaDonador]: la versión pequeña, junto al nombre en chats y «Juntos» (quieta: en listas
//    largas no se anima nada);
//  - [InsigniaDonadorPerfil]: la del perfil, que se arma sola (los títulos del perfil + el número);
//  - las fuentes: [FuentesDonador] las carga al usarlas, [estiloConFuente] las aplica, y
//    [fuenteDeNota] / [TextoNotaDonador] ponen la fuente del autor en su nota musical.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader, rootBundle;

import '../../nucleo/beneficios_donador.dart';
import '../../nucleo/perfil_social.dart' show NotaMusical;
import '../../nucleo/premium.dart';
import '../../nucleo/social.dart' show Social, TituloEspecial;
import '../paginas/perfil_comun.dart' show socialDe;
import '../servicios.dart';
import '../tema.dart';

// =============================================================== fuentes

/// Carga las tipografías de [BeneficiosDonador.fuentes] que no vienen declaradas en el pubspec
/// (las de assets/fuentes_extra) la primera vez que se usan, y avisa al llegar.
class FuentesDonador extends ChangeNotifier {
  FuentesDonador._();
  static final FuentesDonador i = FuentesDonador._();

  final Map<String, Future<void>> _cargas = {};
  final Set<String> _listas = {};

  bool lista(String clave) => BeneficiosDonador.defFuente(clave).archivo == null || _listas.contains(clave);

  Future<void> cargar(String clave) {
    final f = BeneficiosDonador.defFuente(clave);
    final archivo = f.archivo;
    if (archivo == null || f.familia == null) return Future.value();
    return _cargas[f.clave] ??= () async {
      try {
        await (FontLoader(f.familia!)..addFont(rootBundle.load('assets/fuentes_extra/$archivo'))).load();
        _listas.add(f.clave);
        notifyListeners();
      } catch (_) {
        _cargas.remove(f.clave)?.ignore(); // se ve la de siempre y se vuelve a intentar
      }
    }();
  }
}

/// [base] con la tipografía [clave] (y su tamaño y aire corregidos). La predeterminada deja [base] igual.
TextStyle estiloConFuente(String clave, TextStyle base) {
  final f = BeneficiosDonador.defFuente(clave);
  if (f.familia == null) return base;
  unawaited(FuentesDonador.i.cargar(f.clave));
  return base.copyWith(
    fontFamily: f.familia,
    fontWeight: FontWeight.w400, // de un solo grosor: la negrita inventada se ve mal
    fontSize: (base.fontSize ?? 14) * f.tamano,
    height: base.height == null ? null : base.height! * f.alto,
    letterSpacing: f.espacio ?? base.letterSpacing,
  );
}

// =============================================================== quién tiene qué

/// Lo mío, tal como lo verían los demás: insignia solo con beneficios de donador vigentes y fuente solo
/// con beneficios (incluida la prueba).
DistintivoDonador distintivoMio() {
  final p = Premium.i;
  final m = MisBeneficiosDonador.i;
  return DistintivoDonador(
    tipo: p.donaDeVerdad ? p.estado.tipo : null,
    numero: m.numero,
    fuente: p.activo ? m.fuente : BeneficiosDonador.fuentePorDefecto,
  );
}

Social? _social(BuildContext context) {
  try {
    return socialDe(context);
  } catch (_) {
    return null;
  }
}

bool _esYo(BuildContext context, String usuario) {
  try {
    final yo = Caudal.leer(context).cuenta.usuario.trim().toLowerCase();
    return yo.isNotEmpty && yo == usuario.trim().replaceFirst('@', '').toLowerCase();
  } catch (_) {
    return false;
  }
}

/// Lo que se sabe de [usuario] (o de [id]); si aún no se sabe, se pide en lote. [mio] usa lo de la cuenta.
DistintivoDonador? distintivoDe(BuildContext context, {String usuario = '', String id = '', bool? mio}) {
  if (mio ?? (usuario.isNotEmpty && _esYo(context, usuario))) return distintivoMio();
  final s = _social(context);
  if (usuario.trim().isNotEmpty) {
    DistintivosDonador.i.pedir(s, usuario);
    final d = DistintivosDonador.i.de(usuario);
    if (d != null) return d;
  }
  if (id.trim().isNotEmpty) {
    DistintivosDonador.i.pedirId(s, id);
    return DistintivosDonador.i.deId(id);
  }
  return null;
}

/// Lo que hay que escuchar para repintar cuando llega algo nuevo.
final Listenable cambiosDistintivos =
    Listenable.merge([DistintivosDonador.i, MisBeneficiosDonador.i, Premium.i, FuentesDonador.i]);

// =============================================================== notas musicales

/// La fuente del autor de [nota] aplicada a [base] (la predeterminada deja [base] igual). Si aún no se
/// sabe, se pide y devuelve [base]: para repintar al llegar, usa [TextoNotaDonador] (o escucha
/// [cambiosDistintivos]). [usuario] sirve cuando la nota no trae su autor (la del perfil que se mira).
TextStyle fuenteDeNota(BuildContext context, NotaMusical nota, TextStyle base, {String usuario = ''}) {
  final d = distintivoDe(context,
      usuario: nota.autor?.usuario ?? usuario, id: nota.autorId, mio: nota.esMia ? true : null);
  return d == null ? base : estiloConFuente(d.fuente, base);
}

/// Un [Text] con la fuente del autor de la nota; se repinta solo cuando llega la fuente.
class TextoNotaDonador extends StatelessWidget {
  const TextoNotaDonador(this.texto,
      {super.key, required this.nota, this.style, this.maxLines, this.overflow, this.textAlign, this.usuario = ''});
  final String texto;
  final NotaMusical nota;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;
  final TextAlign? textAlign;
  final String usuario;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: cambiosDistintivos,
        builder: (context, _) => Text(texto,
            maxLines: maxLines,
            overflow: overflow,
            textAlign: textAlign,
            style: fuenteDeNota(context, nota, style ?? DefaultTextStyle.of(context).style, usuario: usuario)),
      );
}

// =============================================================== insignia

/// «Donador #12» o «Fundador» con un brillo que la cruza cada pocos segundos. [color] la tiñe (el del
/// perfil); sin él, el acento de la app.
class InsigniaDonador extends StatefulWidget {
  const InsigniaDonador({super.key, required this.distintivo, this.color, this.animar = true});
  final DistintivoDonador distintivo;
  final Color? color;
  final bool animar;

  /// Cada cuánto pasa el brillo (y lo que tarda en cruzar).
  static const ciclo = Duration(milliseconds: 5200);
  static const cruce = 0.22;

  @override
  State<InsigniaDonador> createState() => _InsigniaDonadorState();
}

class _InsigniaDonadorState extends State<InsigniaDonador> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: InsigniaDonador.ciclo);

  void _ajustar() {
    if (widget.animar && !MediaQuery.disableAnimationsOf(context)) {
      if (!_c.isAnimating) _c.repeat();
    } else {
      _c.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ajustar();
  }

  @override
  void didUpdateWidget(covariant InsigniaDonador old) {
    super.didUpdateWidget(old);
    if (old.animar != widget.animar) _ajustar();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.distintivo;
    if (!d.tieneInsignia) return const SizedBox.shrink();
    final tono = widget.color ?? C.acento;
    final oscuro = Color.lerp(tono, const Color(0xFF07080D), 0.62)!;
    final medio = Color.lerp(tono, const Color(0xFF07080D), 0.38)!;
    final claro = Color.lerp(tono, Colors.white, 0.55)!;
    final numero = d.fundador ? 'Caudal' : (d.numero != null ? '#${d.numero}' : null);
    final cuerpo = Container(
      height: 32,
      padding: const EdgeInsets.fromLTRB(5, 0, 13, 0),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        gradient: LinearGradient(colors: [medio, oscuro], begin: Alignment.centerLeft, end: Alignment.centerRight),
        border: Border.all(color: tono.withValues(alpha: 0.6)),
        boxShadow: [BoxShadow(color: tono.withValues(alpha: 0.28), blurRadius: 14, offset: const Offset(0, 3))],
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(shape: BoxShape.circle, color: tono.withValues(alpha: 0.22), border: Border.all(color: claro.withValues(alpha: 0.5))),
          child: Icon(d.fundador ? Icons.auto_awesome_rounded : Icons.favorite_rounded, size: 12, color: claro),
        ),
        const SizedBox(width: 8),
        Text(d.fundador ? 'FUNDADOR' : 'DONADOR',
            style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 1.6, color: Colors.white.withValues(alpha: 0.78))),
        if (numero != null) ...[
          Container(width: 1, height: 14, margin: const EdgeInsets.symmetric(horizontal: 8), color: claro.withValues(alpha: 0.35)),
          Text(numero,
              style: const TextStyle(
                  fontFamily: 'DMSerifDisplay', fontSize: 17, height: 1.0, color: Colors.white, fontFeatures: [FontFeature.liningFigures()])),
        ],
      ]),
    );
    return Semantics(
      label: BeneficiosDonador.etiquetaAccesible(d.tipo ?? '', d.numero),
      excludeSemantics: true,
      child: RepaintBoundary(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: CustomPaint(foregroundPainter: _Brillo(_c), child: cuerpo),
        ),
      ),
    );
  }
}

/// La franja de luz que cruza la insignia al principio de cada ciclo (el resto del tiempo, nada).
class _Brillo extends CustomPainter {
  _Brillo(this.t) : super(repaint: t);
  final Animation<double> t;

  /// Dónde va la franja (0..1 de izquierda a derecha) o null si no está pasando.
  static double? posicion(double v) {
    if (v > InsigniaDonador.cruce) return null;
    final u = Curves.easeInOut.transform(v / InsigniaDonador.cruce);
    return -0.25 + 1.5 * u;
  }

  @override
  void paint(Canvas canvas, Size s) {
    final x = posicion(t.value);
    if (x == null) return;
    final ancho = s.width * 0.55;
    final centro = s.width * x;
    final r = Rect.fromLTWH(centro - ancho / 2, 0, ancho, s.height);
    canvas.save();
    canvas.translate(centro, s.height / 2);
    canvas.skew(-0.5, 0);
    canvas.translate(-centro, -s.height / 2);
    canvas.drawRect(
      r,
      Paint()
        ..blendMode = BlendMode.plus
        ..shader = LinearGradient(colors: [
          Colors.white.withValues(alpha: 0),
          Colors.white.withValues(alpha: 0.32),
          Colors.white.withValues(alpha: 0),
        ], stops: const [0.2, 0.5, 0.8]).createShader(r),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _Brillo old) => old.t != t;
}

/// La insignia pequeña junto al nombre: corazón y número (o estrella si es fundador). Quieta.
class MiniInsigniaDonador extends StatelessWidget {
  const MiniInsigniaDonador({super.key, required this.usuario, this.esMio, this.distintivo});
  final String usuario;
  final bool? esMio;

  /// Para vistas previas: se muestra este sin preguntar.
  final DistintivoDonador? distintivo;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: cambiosDistintivos,
        builder: (context, _) {
          final d = distintivo ?? distintivoDe(context, usuario: usuario, mio: esMio);
          if (d == null || !d.tieneInsignia) return const SizedBox.shrink();
          final tono = C.acento;
          return Tooltip(
            message: BeneficiosDonador.etiquetaAccesible(d.tipo ?? '', d.numero),
            child: Semantics(
              label: BeneficiosDonador.etiquetaAccesible(d.tipo ?? '', d.numero),
              excludeSemantics: true,
              child: Container(
                height: 18,
                padding: EdgeInsets.symmetric(horizontal: d.fundador || d.numero == null ? 4 : 6),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  color: Color.lerp(tono, const Color(0xFF07080D), 0.55),
                  border: Border.all(color: tono.withValues(alpha: 0.5), width: 0.8),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(d.fundador ? Icons.auto_awesome_rounded : Icons.favorite_rounded,
                      size: 10, color: Color.lerp(tono, Colors.white, 0.55)),
                  if (!d.fundador && d.numero != null) ...[
                    const SizedBox(width: 3),
                    Text('${d.numero}',
                        style: const TextStyle(fontFamily: 'DMSerifDisplay', fontSize: 12, height: 1.0, color: Colors.white)),
                  ],
                ]),
              ),
            ),
          );
        },
      );
}

/// La insignia del perfil. Mientras llega el número, los títulos del perfil ya dicen si es donador o
/// fundador (así nunca desaparece); [sinTitulosDonador] quita esos títulos de la fila de chips para que
/// no salgan repetidos.
class InsigniaDonadorPerfil extends StatelessWidget {
  const InsigniaDonadorPerfil({super.key, required this.usuario, required this.titulos, this.esMio = false, this.color});
  final String usuario;
  final List<TituloEspecial> titulos;
  final bool esMio;
  final Color? color;

  static const _claves = {'donador_caudal', 'fundador_caudal'};

  /// Los títulos sin «Donador de Caudal» ni «Fundador de Caudal» (los dice la insignia).
  static List<TituloEspecial> sinTitulosDonador(List<TituloEspecial> t) => [for (final x in t) if (!_claves.contains(x.clave)) x];

  /// El tipo según los títulos vigentes del perfil (el servidor ya quitó los vencidos).
  static String? tipoPorTitulos(List<TituloEspecial> t) => t.any((x) => x.clave == 'fundador_caudal')
      ? 'fundador'
      : (t.any((x) => x.clave == 'donador_caudal') ? 'donador' : null);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: cambiosDistintivos,
        builder: (context, _) {
          final d = distintivoDe(context, usuario: usuario, mio: esMio ? true : null);
          final tipo = esMio ? d?.tipo : (d?.tipo ?? tipoPorTitulos(titulos));
          if (tipo == null) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(top: 10),
            child: InsigniaDonador(distintivo: DistintivoDonador(tipo: tipo, numero: d?.numero), color: color),
          );
        },
      );
}

/// Lo que tarda en pasar el brillo, para las pruebas.
@visibleForTesting
double? posicionBrillo(double v) => _Brillo.posicion(v);

