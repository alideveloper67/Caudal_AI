// Etiquetar amigos en historias y notas (supabase/etiquetas_y_respuestas.sql), como en Instagram:
// la hoja para elegir amigos (buscador, casillas, tope), el editor de chips «@usuario» de los
// compositores y las etiquetas que se ven en el visor de historias y en las notas.
//
// Solo se puede etiquetar a amigos: el servidor descarta en silencio lo demás (no amigos, bloqueos,
// más del tope). Las piezas reciben todo por parámetro para probarse sin servidor.

import 'package:flutter/material.dart';

import '../../nucleo/nube.dart' show Sesion;
import '../../nucleo/perfil_social.dart' show Etiquetas, PersonaBreve;
import '../../nucleo/social.dart' show Contacto, Social;
import '../servicios.dart';
import '../tema.dart';
import 'perfil_comun.dart';

/// Cómo se piden los amigos (se cambia en las pruebas).
typedef CargarAmigos = Future<List<Contacto>> Function();

/// Los amigos de la cuenta abierta (sin sesión: ninguno).
CargarAmigos amigosDeLaCuenta(BuildContext context) {
  Sesion? sesion;
  try {
    sesion = Caudal.leer(context).cuenta.sesion;
  } catch (_) {
    sesion = null;
  }
  final s = sesion;
  return () async => s == null || s.acceso.isEmpty ? const <Contacto>[] : await Social(s).amigos();
}

PersonaBreve _persona(Contacto c) =>
    PersonaBreve(usuario: c.usuario, nombre: c.nombre, fotoUrl: c.fotoUrl, marco: c.marco);

String _llave(String usuario) => usuario.trim().replaceFirst('@', '').toLowerCase();

/// Para buscar sin que importen mayúsculas ni tildes.
String _plano(String t) {
  const de = 'áàäâéèëêíìïîóòöôúùüûñ';
  const a = 'aaaaeeeeiiiioooouuuun';
  final b = StringBuffer();
  for (final ch in t.toLowerCase().split('')) {
    final i = de.indexOf(ch);
    b.write(i >= 0 ? a[i] : ch);
  }
  return b.toString();
}

/// Abre la hoja para elegir a quién etiquetar. Devuelve la lista nueva (null si se cerró sin «Listo»).
Future<List<PersonaBreve>?> elegirEtiquetas(
  BuildContext context, {
  required List<PersonaBreve> elegidas,
  required int tope,
  CargarAmigos? cargar,
}) {
  final c = cargar ?? amigosDeLaCuenta(context);
  return showModalBottomSheet<List<PersonaBreve>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: C.panel,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
    builder: (_) => HojaEtiquetarAmigos(cargar: c, elegidas: elegidas, tope: tope),
  );
}

// ============================================================ la hoja

/// Buscador + lista de amigos con su casilla + «Listo (N)». Al llegar al [tope] avisa con amabilidad.
class HojaEtiquetarAmigos extends StatefulWidget {
  const HojaEtiquetarAmigos({super.key, required this.cargar, required this.tope, this.elegidas = const []});

  final CargarAmigos cargar;
  final int tope;
  final List<PersonaBreve> elegidas;

  @override
  State<HojaEtiquetarAmigos> createState() => HojaEtiquetarAmigosState();
}

class HojaEtiquetarAmigosState extends State<HojaEtiquetarAmigos> {
  late final List<PersonaBreve> elegidas = [...widget.elegidas.take(widget.tope)];
  List<Contacto>? _amigos;
  String? _error;
  bool _avisoTope = false;
  final _buscar = TextEditingController();

  @override
  void initState() {
    super.initState();
    _buscar.addListener(() => setState(() {}));
    _cargar();
  }

  @override
  void dispose() {
    _buscar.dispose();
    super.dispose();
  }

  Future<void> _cargar() async {
    setState(() {
      _error = null;
      _amigos = null;
    });
    try {
      final l = await widget.cargar();
      if (mounted) setState(() => _amigos = l);
    } catch (e) {
      if (mounted) setState(() => _error = Social.error(e));
    }
  }

  bool _elegida(String usuario) => elegidas.any((p) => _llave(p.usuario) == _llave(usuario));

  void alternar(Contacto c) {
    setState(() {
      if (_elegida(c.usuario)) {
        elegidas.removeWhere((p) => _llave(p.usuario) == _llave(c.usuario));
        _avisoTope = false;
      } else if (elegidas.length >= widget.tope) {
        _avisoTope = true;
      } else {
        elegidas.add(_persona(c));
      }
    });
  }

  List<Contacto> get _filtrados {
    final q = _plano(_buscar.text.trim().replaceFirst('@', ''));
    final l = _amigos ?? const <Contacto>[];
    if (q.isEmpty) return l;
    return [for (final c in l) if (_plano(c.usuario).contains(q) || _plano(c.nombre).contains(q)) c];
  }

  @override
  Widget build(BuildContext context) {
    final alto = MediaQuery.sizeOf(context).height;
    final amigos = _amigos;
    final filtrados = _filtrados;
    Widget cuerpo;
    if (_error != null) {
      cuerpo = _Mensaje(
        icono: Icons.wifi_off_rounded,
        texto: _error!,
        extra: TextButton.icon(onPressed: _cargar, icon: const Icon(Icons.refresh_rounded), label: const Text('Reintentar')),
      );
    } else if (amigos == null) {
      cuerpo = const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()));
    } else if (amigos.isEmpty) {
      cuerpo = const _Mensaje(
        icono: Icons.group_add_rounded,
        texto: 'Aún no tienes amigos en Caudal. Solo se puede etiquetar a amigos: '
            'agrega a alguien desde su perfil y vuelve aquí.',
      );
    } else if (filtrados.isEmpty) {
      cuerpo = _Mensaje(icono: Icons.search_off_rounded, texto: 'Ninguno de tus amigos coincide con «${_buscar.text.trim()}».');
    } else {
      cuerpo = ListView.builder(
        shrinkWrap: true,
        itemCount: filtrados.length,
        itemBuilder: (_, i) {
          final c = filtrados[i];
          final si = _elegida(c.usuario);
          final nombre = c.nombre.trim().isEmpty ? c.usuario : c.nombre.trim();
          return CheckboxListTile(
            key: ValueKey('amigo_${c.usuario}'),
            value: si,
            onChanged: (_) => alternar(c),
            controlAffinity: ListTileControlAffinity.trailing,
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            secondary: AvatarPerfil(nombre: nombre, fotoUrl: c.fotoUrl, radio: 20, marco: c.marco),
            title: Text(nombre, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text('@${c.usuario}', maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
          );
        },
      );
    }
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: alto * 0.85),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Center(
                child: Container(
                  margin: const EdgeInsets.only(top: 10, bottom: 8),
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(color: C.texto3, borderRadius: BorderRadius.circular(2)),
                ),
              ),
              const Text('Etiquetar amigos', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
              const SizedBox(height: 2),
              Text('Solo puedes etiquetar a tus amigos, hasta ${widget.tope}. Les llegará un aviso.', style: estiloSecundario),
              const SizedBox(height: 12),
              if ((amigos?.length ?? 0) > 0)
                TextField(
                  controller: _buscar,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Buscar entre tus amigos',
                    prefixIcon: const Icon(Icons.search_rounded, size: 20),
                    filled: true,
                    fillColor: C.superficie2,
                    isDense: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                  ),
                ),
              AnimatedSize(
                duration: Mov.rapido,
                child: _avisoTope
                    ? Container(
                        key: const ValueKey('aviso_tope'),
                        width: double.infinity,
                        margin: const EdgeInsets.only(top: 10),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                        decoration: BoxDecoration(color: C.acento.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(12)),
                        child: Row(children: [
                          Icon(Icons.info_outline_rounded, size: 18, color: C.acento),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text('Ya elegiste a ${widget.tope}, el máximo. Quita a alguien para sumar a otra persona.',
                                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                          ),
                        ]),
                      )
                    : const SizedBox(width: double.infinity),
              ),
              const SizedBox(height: 6),
              Flexible(child: cuerpo),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: () => Navigator.of(context).pop(List<PersonaBreve>.unmodifiable(elegidas)),
                icon: const Icon(Icons.check_rounded),
                label: Text('Listo (${elegidas.length})'),
                style: FilledButton.styleFrom(
                  backgroundColor: C.acento,
                  foregroundColor: C.acentoTexto,
                  minimumSize: const Size.fromHeight(50),
                  shape: const StadiumBorder(),
                  textStyle: const TextStyle(fontWeight: FontWeight.w900),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Mensaje extends StatelessWidget {
  const _Mensaje({required this.icono, required this.texto, this.extra});
  final IconData icono;
  final String texto;
  final Widget? extra;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icono, size: 38, color: C.texto3),
          const SizedBox(height: 10),
          Text(texto, textAlign: TextAlign.center, style: estiloSecundario),
          ?extra,
        ]),
      );
}

// ============================================================ en los compositores

/// Los chips «@usuario» quitables y el botón «Etiquetar» (abre la hoja). Para historias y notas.
class EditorEtiquetas extends StatelessWidget {
  const EditorEtiquetas({
    super.key,
    required this.etiquetas,
    required this.tope,
    required this.alCambiar,
    this.cargar,
    this.color,
    this.activo = true,
  });

  final List<PersonaBreve> etiquetas;
  final int tope;
  final ValueChanged<List<PersonaBreve>> alCambiar;
  final CargarAmigos? cargar;
  final Color? color;
  final bool activo;

  Future<void> _abrir(BuildContext context) async {
    final r = await elegirEtiquetas(context, elegidas: etiquetas, tope: tope, cargar: cargar);
    if (r != null) alCambiar(r);
  }

  @override
  Widget build(BuildContext context) {
    final tono = color ?? C.acento;
    return Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
      for (final p in etiquetas)
        InputChip(
          key: ValueKey('etiqueta_${p.usuario}'),
          avatar: AvatarPerfil(nombre: p.visible, fotoUrl: p.fotoUrl, radio: 11),
          label: Text('@${p.usuario}', style: const TextStyle(fontWeight: FontWeight.w700)),
          onDeleted: activo ? () => alCambiar([for (final x in etiquetas) if (x.usuario != p.usuario) x]) : null,
          deleteButtonTooltipMessage: 'Quitar a @${p.usuario}',
          backgroundColor: tono.withValues(alpha: 0.14),
          side: BorderSide(color: tono.withValues(alpha: 0.35)),
          shape: const StadiumBorder(),
        ),
      ActionChip(
        key: const ValueKey('boton_etiquetar'),
        onPressed: activo ? () => _abrir(context) : null,
        avatar: Icon(Icons.person_add_alt_1_rounded, size: 18, color: tono),
        label: Text(etiquetas.isEmpty ? 'Etiquetar' : 'Etiquetar (${etiquetas.length}/$tope)',
            style: TextStyle(fontWeight: FontWeight.w800, color: tono)),
        backgroundColor: C.superficie2,
        side: BorderSide(color: tono.withValues(alpha: 0.35)),
        shape: const StadiumBorder(),
        tooltip: 'Etiquetar amigos',
      ),
    ]);
  }
}

// ============================================================ al ver

/// La lista completa de etiquetados (cuando no caben todos). Tocar a alguien llama a [alTocar].
Future<void> verEtiquetados(BuildContext context, List<PersonaBreve> etiquetas, ValueChanged<String> alTocar) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: C.panel,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (c) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * 0.7),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 16, 16, 12), children: [
            const Padding(
              padding: EdgeInsets.only(left: 4, bottom: 8),
              child: Text('Con', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
            ),
            for (final p in etiquetas)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: AvatarPerfil(nombre: p.visible, fotoUrl: p.fotoUrl, radio: 20, marco: p.marco),
                title: Text(p.visible, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text('@${p.usuario}', style: estiloSecundario),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  Navigator.of(c).pop();
                  alTocar(p.usuario);
                },
              ),
          ]),
        ),
      ),
    );

/// Burbujas con foto + «@usuario» encima de una historia (fondo oscuro translúcido). Muestra hasta
/// [maximo] y un «+N» que abre la lista entera. Tocar a alguien llama a [alTocar] con su usuario.
class EtiquetasSobreHistoria extends StatelessWidget {
  const EtiquetasSobreHistoria({super.key, required this.etiquetas, required this.alTocar, this.alVerTodas, this.maximo = 3});

  final List<PersonaBreve> etiquetas;
  final ValueChanged<String> alTocar;
  final VoidCallback? alVerTodas;
  final int maximo;

  Widget _pastilla({required Widget hijo, required VoidCallback alPulsar, required String etiqueta}) => Semantics(
        button: true,
        label: etiqueta,
        excludeSemantics: true,
        child: Material(
          color: Colors.black.withValues(alpha: 0.45),
          shape: const StadiumBorder(),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: alPulsar,
            child: Padding(padding: const EdgeInsets.fromLTRB(4, 4, 10, 4), child: hijo),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (etiquetas.isEmpty) return const SizedBox.shrink();
    final visibles = etiquetas.take(maximo).toList();
    final resto = etiquetas.length - visibles.length;
    const blanco = TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12.5);
    return Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
      const Icon(Icons.person_rounded, size: 16, color: Colors.white, shadows: [Shadow(color: Colors.black54, blurRadius: 6)]),
      for (final p in visibles)
        _pastilla(
          etiqueta: 'Ver el perfil de @${p.usuario}',
          alPulsar: () => alTocar(p.usuario),
          hijo: Row(mainAxisSize: MainAxisSize.min, children: [
            AvatarPerfil(nombre: p.visible, fotoUrl: p.fotoUrl, radio: 10),
            const SizedBox(width: 5),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 120),
              child: Text('@${p.usuario}', maxLines: 1, overflow: TextOverflow.ellipsis, style: blanco),
            ),
          ]),
        ),
      if (resto > 0)
        _pastilla(
          etiqueta: 'Ver a las $resto personas más etiquetadas',
          alPulsar: alVerTodas ?? () {},
          hijo: Padding(padding: const EdgeInsets.only(left: 6), child: Text('+$resto', style: blanco)),
        ),
    ]);
  }
}

/// «con @beto, @caro y @dani», discreto; cada @ se puede tocar. Para la nota en grande.
class LineaEtiquetas extends StatelessWidget {
  const LineaEtiquetas({super.key, required this.etiquetas, required this.alTocar, this.centrar = true});

  final List<PersonaBreve> etiquetas;
  final ValueChanged<String> alTocar;
  final bool centrar;

  @override
  Widget build(BuildContext context) {
    if (etiquetas.isEmpty) return const SizedBox.shrink();
    final n = etiquetas.length;
    final partes = <Widget>[
      const Padding(padding: EdgeInsets.only(right: 4), child: Icon(Icons.person_rounded, size: 16, color: C.texto3)),
      const Text('con ', style: estiloSecundario),
    ];
    for (var i = 0; i < n; i++) {
      final p = etiquetas[i];
      partes.add(Semantics(
        button: true,
        label: 'Ver el perfil de @${p.usuario}',
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => alTocar(p.usuario),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text('@${p.usuario}', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: C.acento)),
          ),
        ),
      ));
      if (i < n - 2) partes.add(const Text(', ', style: estiloSecundario));
      if (i == n - 2) partes.add(const Text(' y ', style: estiloSecundario));
    }
    return Semantics(
      label: Etiquetas.frase(etiquetas),
      child: Wrap(
        alignment: centrar ? WrapAlignment.center : WrapAlignment.start,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: partes,
      ),
    );
  }
}
