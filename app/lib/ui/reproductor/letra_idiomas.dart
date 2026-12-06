import 'package:flutter/material.dart';

import '../../nucleo/ajustes.dart';
import '../../nucleo/palabras_aprendidas.dart';
import '../../nucleo/traducciones_guardadas.dart';
import '../../nucleo/traductor.dart';
import '../servicios.dart';
import '../tema.dart';

/// Idiomas de la letra: qué se ve debajo de cada verso y el «modo aprender».
///
/// - Capas (se combinan como se quiera): Original · Pronunciación · Traducción. La pronunciación es la letra en
///   letras latinas (romaji, romanización del coreano, pinyin, cirílico), de [Traductor.pronunciar].
/// - Modo aprender: tocar una palabra de la letra abre una tarjetita con la palabra, cómo se pronuncia y qué
///   significa; «Guardar palabra» la lleva a «Mis palabras», donde se repasan.
///
/// Mismos ajustes y textos que en el escritorio (escritorio/descargador/ui/letra_idiomas.py).
const ajOriginal = 'letra_ver_original';
const ajPronunciacion = 'letra_pronunciacion';
const ajTraduccion = 'traducir_letra';
const ajAprender = 'letra_aprender';

/// A qué idioma se traduce la letra: '' = el del teléfono.
const ajTraducirA = 'letra_traducir_a';

/// Los idiomas que se pueden elegir para la traducción (el primero, '' = el del teléfono).
const idiomasTraduccion = <(String, String)>[
  ('', 'El de tu teléfono'),
  ('es', 'Español'), ('en', 'Inglés'), ('pt', 'Portugués'), ('fr', 'Francés'), ('it', 'Italiano'),
  ('de', 'Alemán'), ('ja', 'Japonés'), ('ko', 'Coreano'), ('zh-CN', 'Chino'), ('ru', 'Ruso'),
];

/// El idioma al que se traduce la letra ahora mismo («es», «en»…): el elegido o el del teléfono.
String destinoTraduccion(Ajustes? a) {
  String elegido = '';
  try {
    elegido = a?.texto(ajTraducirA).trim() ?? '';
  } catch (_) {}
  return elegido.isNotEmpty ? elegido : Traductor.destinoActual();
}

/// «Español», «Inglés»… del idioma al que se traduce.
String nombreDestinoTraduccion(Ajustes? a) {
  final d = destinoTraduccion(a);
  for (final (c, n) in idiomasTraduccion) {
    if (c.isNotEmpty && c == d) return n;
  }
  return nombreIdioma(d);
}

/// (original, pronunciación, traducción) que se quieren ver. Si se apagan las tres, el original.
({bool original, bool pronunciacion, bool traduccion}) capasLetra(Ajustes a) {
  final p = a.sino(ajPronunciacion);
  final t = a.sino(ajTraduccion);
  final o = a.sino(ajOriginal) || !(p || t);
  return (original: o, pronunciacion: p, traduccion: t);
}

/// Cambia una capa sin dejar nunca la letra en blanco.
void ponerCapa(Ajustes a, String clave, bool valor) {
  a.poner(clave, valor);
  final c = capasLetra(a);
  if (!a.sino(ajOriginal) && !c.pronunciacion && !c.traduccion) a.poner(ajOriginal, true);
}

/// Qué va en grande y qué debajo de un verso: (principal, [(«pron»|«trad», texto)]). Con el original apagado,
/// lo grande pasa a ser la pronunciación (o la traducción) si la línea la tiene; una línea que no la necesita
/// (ya en letras latinas) se sigue viendo tal cual.
(String, List<(String, String)>) elegirCapas(String texto, String pronunciacion, String traduccion, Ajustes a) {
  final c = capasLetra(a);
  final pron = c.pronunciacion ? pronunciacion.trim() : '';
  final trad = c.traduccion ? traduccion.trim() : '';
  if (c.original || (pron.isEmpty && trad.isEmpty)) {
    return (texto, [if (pron.isNotEmpty) ('pron', pron), if (trad.isNotEmpty) ('trad', trad)]);
  }
  if (pron.isNotEmpty) return (pron, [if (trad.isNotEmpty) ('trad', trad)]);
  return (trad, const []);
}

/// La pronunciación: cursiva y de un tono cálido, para no confundirla con la traducción.
const colorPronunciacion = Color(0xFFFFE4B2);

/// Lo que va bajo un verso: la pronunciación y la traducción, una bajo otra.
class DebajoDelVerso extends StatelessWidget {
  const DebajoDelVerso({super.key, required this.capas, required this.color, this.tamano = 17,
      this.alinear = TextAlign.start});
  final List<(String, String)> capas;

  /// El color del verso (lo de debajo va del mismo tono, más tenue).
  final Color color;
  final double tamano;
  final TextAlign alinear;

  @override
  Widget build(BuildContext context) {
    if (capas.isEmpty) return const SizedBox.shrink();
    final centro = alinear == TextAlign.center;
    return Column(
      crossAxisAlignment: centro ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (tipo, texto) in capas)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 260),
              textAlign: alinear,
              style: tipo == 'pron'
                  ? TextStyle(fontSize: tamano, fontStyle: FontStyle.italic, fontWeight: FontWeight.w500,
                      height: 1.25, color: colorPronunciacion.withValues(alpha: color.a * 0.85))
                  : TextStyle(fontSize: tamano, fontWeight: FontWeight.w600, height: 1.25,
                      color: color.withValues(alpha: color.a * 0.78)),
              child: Text(texto, textAlign: alinear),
            ),
          ),
      ],
    );
  }
}

// ------------------------------------------------------------------ qué palabra se tocó

/// La palabra de [texto] bajo [punto] (coordenadas del texto pintado con [estilo] en [ancho]), sin signos
/// alrededor; null si se tocó un hueco.
String? palabraEnTexto(String texto, TextStyle estilo, double ancho, Offset punto,
    {TextAlign alinear = TextAlign.start, TextDirection direccion = TextDirection.ltr}) {
  final tp = TextPainter(
    text: TextSpan(text: texto, style: estilo),
    textAlign: alinear,
    textDirection: direccion,
    textWidthBasis: TextWidthBasis.longestLine,
  )..layout(maxWidth: ancho);
  if (punto.dy < 0 || punto.dy > tp.height) return null;
  final pos = tp.getPositionForOffset(punto).offset;
  final rango = tp.getWordBoundary(TextPosition(offset: pos.clamp(0, texto.length)));
  if (rango.isCollapsed) return null;
  // ¿el dedo cae de verdad sobre la palabra? (no en el hueco de al lado)
  final cajas = tp.getBoxesForSelection(TextSelection(baseOffset: rango.start, extentOffset: rango.end));
  final dentro = cajas.any((b) => b.toRect().inflate(6).contains(punto));
  final w = Traductor.limpiarPalabra(texto.substring(rango.start, rango.end));
  return dentro && w.isNotEmpty ? w : null;
}

/// Envuelve un verso: en el modo aprender, tocar una de sus palabras abre su tarjeta (y no salta la canción).
class ToqueDePalabra extends StatelessWidget {
  const ToqueDePalabra({super.key, required this.texto, required this.estilo, required this.child,
      this.alinear = TextAlign.start, this.cancion = '', this.artista = ''});
  final String texto;

  /// El estilo con el que se pinta el verso (con su tipo de letra).
  final TextStyle estilo;
  final Widget child;
  final TextAlign alinear;
  final String cancion, artista;

  @override
  Widget build(BuildContext context) {
    final s = Caudal.leer(context);
    if (!s.ajustes.sino(ajAprender)) return child;
    return LayoutBuilder(
      builder: (context, c) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) {
          final w = palabraEnTexto(texto, estilo, c.maxWidth, d.localPosition,
              alinear: alinear, direccion: Directionality.of(context));
          if (w == null) return;
          // de qué canción es (para recordarlo en «Mis palabras»)
          final p = s.reproductor.actual;
          mostrarPalabra(context, w,
              cancion: cancion.isNotEmpty ? cancion : '${p?['titulo'] ?? ''}',
              artista: artista.isNotEmpty ? artista : '${p?['artista'] ?? ''}');
        },
        child: child,
      ),
    );
  }
}

// ------------------------------------------------------------------ el botón y su hoja

/// La hoja de la flechita de «Traducir»: las capas, el modo aprender y «Mis palabras».
Future<void> mostrarIdiomasLetra(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (_) => const HojaIdiomasLetra(),
    );

class HojaIdiomasLetra extends StatelessWidget {
  const HojaIdiomasLetra({super.key});

  @override
  Widget build(BuildContext context) {
    final a = Caudal.leer(context).ajustes;
    return ListenableBuilder(
      listenable: Listenable.merge([a, PalabrasAprendidas.i]),
      builder: (context, _) {
        final c = capasLetra(a);
        final n = PalabrasAprendidas.i.todas().length;
        Widget chip(String nombre, String clave, bool puesto, IconData icono) => FilterChip(
              label: Text(nombre),
              avatar: Icon(icono, size: 18),
              selected: puesto,
              showCheckmark: false,
              onSelected: (si) => ponerCapa(a, clave, si),
              labelStyle: TextStyle(fontWeight: FontWeight.w700, color: puesto ? C.acentoTexto : C.texto),
              selectedColor: C.acento,
              backgroundColor: C.superficie2,
              side: BorderSide(color: puesto ? C.acento : C.borde),
            );
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              const Text('Qué se ve en la letra', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              const Text('Combínalas como quieras. La pronunciación es la letra en letras latinas '
                  '(romaji, coreano, pinyin, cirílico).', style: TextStyle(fontSize: 13, color: C.texto2)),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                chip('Original', ajOriginal, c.original, Icons.notes_rounded),
                chip('Pronunciación', ajPronunciacion, c.pronunciacion, Icons.record_voice_over_rounded),
                chip('Traducción', ajTraduccion, c.traduccion, Icons.translate_rounded),
              ]),
              if (c.traduccion) ...[
                const SizedBox(height: 10),
                ElegirIdiomaTraduccion(ajustes: a),
              ],
              const SizedBox(height: 12),
              Divider(color: C.borde, height: 20),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                value: a.sino(ajAprender),
                onChanged: (si) => a.poner(ajAprender, si),
                title: const Text('Modo aprender', style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: const Text('Toca una palabra de la letra para ver qué significa y guardarla.',
                    style: TextStyle(color: C.texto2, fontSize: 13)),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.bookmark_rounded),
                title: Text(n > 0 ? 'Mis palabras ($n)' : 'Mis palabras',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: const Text('Las que guardaste, por idioma, para repasarlas.',
                    style: TextStyle(color: C.texto2, fontSize: 13)),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  Navigator.of(context).pop();
                  abrirMisPalabras(context);
                },
              ),
            ]),
          ),
        );
      },
    );
  }
}

/// «Traducir al: Español ▾»: el idioma de la traducción (por defecto, el del teléfono).
class ElegirIdiomaTraduccion extends StatelessWidget {
  const ElegirIdiomaTraduccion({super.key, required this.ajustes});
  final Ajustes ajustes;

  @override
  Widget build(BuildContext context) {
    final elegido = ajustes.texto(ajTraducirA);
    final valor = idiomasTraduccion.any((x) => x.$1 == elegido) ? elegido : '';
    return Row(children: [
      const Icon(Icons.language_rounded, size: 20, color: C.texto2),
      const SizedBox(width: 10),
      const Text('Traducir al', style: TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(width: 12),
      Expanded(
        child: DropdownButton<String>(
          value: valor,
          isExpanded: true,
          underline: const SizedBox.shrink(),
          borderRadius: BorderRadius.circular(14),
          dropdownColor: C.superficie2,
          items: [
            for (final (c, n) in idiomasTraduccion)
              DropdownMenuItem(
                value: c,
                child: Text(c.isEmpty ? '$n (${nombreIdioma(Traductor.destinoActual())})' : n,
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
          ],
          onChanged: (v) => ajustes.poner(ajTraducirA, v ?? ''),
        ),
      ),
    ]);
  }
}

/// Ajustes › Letra: la traducción de la letra (encendida o no, a qué idioma y las guardadas para verlas sin
/// conexión). La misma traducción sale en la letra, en el karaoke y en las historias.
class TarjetaTraduccionLetra extends StatelessWidget {
  const TarjetaTraduccionLetra({super.key, this.guardadas});

  /// Para pruebas: otro almacén.
  final TraduccionesGuardadas? guardadas;

  @override
  Widget build(BuildContext context) {
    final a = Caudal.leer(context).ajustes;
    final g = guardadas ?? TraduccionesGuardadas.i;
    g.cargar();
    return ListenableBuilder(
      listenable: Listenable.merge([a, g]),
      builder: (context, _) {
        final on = a.sino(ajTraduccion);
        final n = g.cuantas;
        return Container(
          padding: const EdgeInsets.fromLTRB(16, 6, 12, 10),
          decoration: BoxDecoration(color: C.superficie2, borderRadius: BorderRadius.circular(18)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              value: on,
              onChanged: (si) => ponerCapa(a, ajTraduccion, si),
              secondary: const Icon(Icons.translate_rounded),
              title: const Text('Traducir la letra', style: TextStyle(fontWeight: FontWeight.w800)),
              subtitle: Text(
                  on
                      ? 'Debajo de cada verso, en ${nombreDestinoTraduccion(a).toLowerCase()}. También en el karaoke y '
                          'en las historias.'
                      : 'Apagada. Enciéndela para ver qué dice cada verso.',
                  style: const TextStyle(color: C.texto2, fontSize: 13)),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              child: !on
                  ? const SizedBox(width: double.infinity)
                  : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      ElegirIdiomaTraduccion(ajustes: a),
                      const SizedBox(height: 4),
                      Row(children: [
                        const Icon(Icons.offline_pin_rounded, size: 20, color: C.texto2),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                              n == 0
                                  ? 'Lo que traduzcas se guarda para verlo sin conexión.'
                                  : '$n ${n == 1 ? 'letra traducida guardada' : 'letras traducidas guardadas'} '
                                      'para verlas sin conexión.',
                              style: const TextStyle(color: C.texto2, fontSize: 13)),
                        ),
                        if (n > 0)
                          TextButton(onPressed: g.borrarTodo, child: const Text('Borrar')),
                      ]),
                    ]),
            ),
          ]),
        );
      },
    );
  }
}

// ------------------------------------------------------------------ la tarjeta de una palabra

/// Abre la tarjeta de [palabra] (modo aprender) y busca su significado.
Future<void> mostrarPalabra(BuildContext context, String palabra, {String cancion = '', String artista = ''}) {
  PalabrasAprendidas.i.cargar();
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 520),
    builder: (_) => TarjetaPalabra(palabra: palabra, cancion: cancion, artista: artista),
  );
}

class TarjetaPalabra extends StatefulWidget {
  const TarjetaPalabra({super.key, required this.palabra, this.cancion = '', this.artista = ''});
  final String palabra;
  final String cancion, artista;

  @override
  State<TarjetaPalabra> createState() => _TarjetaPalabraState();
}

class _TarjetaPalabraState extends State<TarjetaPalabra> {
  late Future<PalabraTraducida?> _busca = Traductor.traducirPalabra(widget.palabra);

  @override
  Widget build(BuildContext context) => FutureBuilder<PalabraTraducida?>(
        future: _busca,
        builder: (context, f) {
          final buscando = f.connectionState != ConnectionState.done;
          final d = f.data;
          final idioma = d?.idioma ?? '';
          return ListenableBuilder(
            listenable: PalabrasAprendidas.i,
            builder: (context, _) {
              final guardada = d != null && PalabrasAprendidas.i.esta(d.palabra, idioma);
              return SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(22, 0, 22, 18),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text(idioma.isEmpty ? 'PALABRA' : nombreIdioma(idioma).toUpperCase(),
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1,
                            color: C.texto3)),
                    const SizedBox(height: 2),
                    Text(d?.palabra ?? widget.palabra,
                        style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800)),
                    if ((d?.pronunciacion ?? '').isNotEmpty)
                      Text(d!.pronunciacion, style: TextStyle(fontSize: 16, fontStyle: FontStyle.italic,
                          fontWeight: FontWeight.w600, color: C.acentoAlto)),
                    const SizedBox(height: 6),
                    Text(
                      buscando
                          ? 'Buscando su significado…'
                          : d == null
                              ? 'No se pudo buscar el significado. Revisa tu conexión y vuelve a intentarlo.'
                              : d.significado.isEmpty
                                  ? 'Esta palabra no tiene traducción (es un nombre o una expresión).'
                                  : d.significado,
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: C.texto2),
                    ),
                    const SizedBox(height: 16),
                    Wrap(spacing: 10, runSpacing: 8, children: [
                      if (!buscando && d == null)
                        FilledButton.icon(
                          onPressed: () => setState(() => _busca = Traductor.traducirPalabra(widget.palabra)),
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('Reintentar'),
                        )
                      else
                        FilledButton.icon(
                          onPressed: d == null
                              ? null
                              : () {
                                  if (guardada) {
                                    PalabrasAprendidas.i.quitar(d.palabra, idioma);
                                  } else {
                                    PalabrasAprendidas.i.guardar(d.palabra, idioma,
                                        pronunciacion: d.pronunciacion, significado: d.significado,
                                        cancion: widget.cancion, artista: widget.artista);
                                  }
                                },
                          icon: Icon(guardada ? Icons.check_rounded : Icons.bookmark_add_rounded),
                          label: Text(guardada ? 'Guardada' : 'Guardar palabra'),
                        ),
                      OutlinedButton(
                        onPressed: () {
                          Navigator.of(context).pop();
                          abrirMisPalabras(context);
                        },
                        child: const Text('Mis palabras'),
                      ),
                    ]),
                  ]),
                ),
              );
            },
          );
        },
      );
}

// ------------------------------------------------------------------ Mis palabras

void abrirMisPalabras(BuildContext context) {
  PalabrasAprendidas.i.cargar();
  Navigator.of(context, rootNavigator: true)
      .push(MaterialPageRoute<void>(builder: (_) => const MisPalabrasPagina()));
}

/// Las palabras guardadas, por idioma. «Repasar» esconde los significados: se descubren con un toque y se
/// marca si se sabía.
class MisPalabrasPagina extends StatefulWidget {
  const MisPalabrasPagina({super.key, this.almacen});

  /// Para pruebas: otro almacén.
  final PalabrasAprendidas? almacen;

  @override
  State<MisPalabrasPagina> createState() => _MisPalabrasPaginaState();
}

class _MisPalabrasPaginaState extends State<MisPalabrasPagina> {
  late final PalabrasAprendidas _a = widget.almacen ?? PalabrasAprendidas.i;
  String _idioma = '';
  bool _repasando = false;
  final Set<String> _vistas = {};

  @override
  void initState() {
    super.initState();
    _a.cargar();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Mis palabras'),
          actions: [
            ListenableBuilder(
              listenable: _a,
              builder: (context, _) => Padding(
                padding: const EdgeInsets.only(right: 8),
                child: FilterChip(
                  label: const Text('Repasar'),
                  avatar: const Icon(Icons.school_rounded, size: 18),
                  selected: _repasando,
                  showCheckmark: false,
                  onSelected: _a.todas().isEmpty ? null : (si) => setState(() {
                        _repasando = si;
                        _vistas.clear();
                      }),
                  labelStyle: TextStyle(fontWeight: FontWeight.w700, color: _repasando ? C.acentoTexto : C.texto),
                  selectedColor: C.acento,
                ),
              ),
            ),
          ],
        ),
        body: ListenableBuilder(listenable: _a, builder: (context, _) => _cuerpo()),
      );

  Widget _cuerpo() {
    final idiomas = _a.idiomas();
    if (idiomas.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Text(
            'Aún no has guardado palabras.\nEn la letra, toca la flechita de «Traducir», enciende «Modo aprender» '
            'y toca una palabra.',
            textAlign: TextAlign.center,
            style: TextStyle(color: C.texto2, fontSize: 15, height: 1.4),
          ),
        ),
      );
    }
    if (!idiomas.any((x) => x.$1 == _idioma)) _idioma = idiomas.first.$1;
    final palabras = _a.todas(_idioma);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        height: 52,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          children: [
            for (final (codigo, n) in idiomas)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text('${nombreIdioma(codigo)} · $n'),
                  selected: codigo == _idioma,
                  showCheckmark: false,
                  onSelected: (_) => setState(() {
                    _idioma = codigo;
                    _vistas.clear();
                  }),
                  labelStyle: TextStyle(fontWeight: FontWeight.w700,
                      color: codigo == _idioma ? C.acentoTexto : C.texto),
                  selectedColor: C.acento,
                ),
              ),
          ],
        ),
      ),
      if (_repasando)
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 4, 20, 4),
          child: Text('Toca una palabra para ver qué significa.', style: TextStyle(color: C.texto2, fontSize: 13)),
        ),
      Expanded(
        child: ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          itemCount: palabras.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (_, i) => _tarjeta(palabras[i]),
        ),
      ),
    ]);
  }

  Widget _tarjeta(Map<String, dynamic> d) {
    final palabra = '${d['palabra']}';
    final idioma = '${d['idioma'] ?? ''}';
    final clave = '$idioma|$palabra';
    final oculto = _repasando && !_vistas.contains(clave);
    final pron = '${d['pronunciacion'] ?? ''}';
    final sig = '${d['significado'] ?? ''}';
    final cancion = '${d['cancion'] ?? ''}';
    final artista = '${d['artista'] ?? ''}';
    return Material(
      color: C.superficie2,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: oculto ? () => setState(() => _vistas.add(clave)) : null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(palabra, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                if (pron.isNotEmpty)
                  Text(pron, style: TextStyle(fontSize: 14, fontStyle: FontStyle.italic, color: C.acentoAlto)),
                const SizedBox(height: 2),
                Text(oculto ? '· · ·  toca para descubrir' : (sig.isEmpty ? '(sin traducción)' : sig),
                    style: TextStyle(fontSize: 15, color: oculto ? C.texto3 : C.texto2)),
                if (cancion.isNotEmpty && !oculto)
                  Text('De «$cancion»${artista.isNotEmpty ? ' · $artista' : ''}',
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: C.texto3)),
              ]),
            ),
            if (_repasando && !oculto) ...[
              IconButton.filled(
                tooltip: 'La sabía',
                onPressed: () => _repasada(palabra, idioma, clave, true),
                icon: const Icon(Icons.check_rounded),
              ),
              IconButton.filledTonal(
                tooltip: 'Otra vez',
                onPressed: () => _repasada(palabra, idioma, clave, false),
                icon: const Icon(Icons.replay_rounded),
              ),
            ] else if (!_repasando)
              IconButton(
                tooltip: 'Quitar de Mis palabras',
                onPressed: () => _a.quitar(palabra, idioma),
                icon: const Icon(Icons.delete_outline_rounded),
              ),
          ]),
        ),
      ),
    );
  }

  void _repasada(String palabra, String idioma, String clave, bool sabida) {
    _a.repasada(palabra, idioma, sabida);
    setState(() => _vistas.remove(clave));
  }
}
