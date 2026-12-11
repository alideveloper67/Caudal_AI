import 'package:flutter/material.dart';

import '../../nucleo/nube.dart';
import '../../nucleo/social.dart';
import '../comunes.dart';
import '../servicios.dart';
import '../tema.dart';
import 'perfil_comun.dart';

/// Un aviso abajo, si la app está montada (en las pruebas puede no estarlo).
void _avisar(BuildContext context, String texto) {
  final w = context.getElementForInheritedWidgetOfExactType<Caudal>()?.widget;
  if (w is Caudal) w.s.avisar(texto);
}

/// El icono de cada módulo de la moderación (el mismo en el panel y en «Moderación»).
IconData iconoModulo(String clave) => switch (clave) {
      ModuloModeracion.revision => Icons.fact_check_rounded,
      ModuloModeracion.grupos => Icons.forum_rounded,
      ModuloModeracion.mascotas => Icons.pets_rounded,
      ModuloModeracion.retos => Icons.emoji_events_rounded,
      _ => Icons.shield_rounded,
    };

/// Chip pequeño con el nombre de un módulo.
class ChipModulo extends StatelessWidget {
  const ChipModulo({super.key, required this.clave});
  final String clave;

  @override
  Widget build(BuildContext context) {
    final m = ModuloModeracion.de(clave);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: C.acento.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(10)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(iconoModulo(clave), size: 13, color: C.acento),
        const SizedBox(width: 4),
        Text(m?.nombre ?? clave, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: C.acento)),
      ]),
    );
  }
}

/// Etiqueta «Dueño».
class _EtiquetaDueno extends StatelessWidget {
  const _EtiquetaDueno();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: const Color(0xFFF5C451).withValues(alpha: 0.18), borderRadius: BorderRadius.circular(10)),
        child: const Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.workspace_premium_rounded, size: 13, color: Color(0xFFF5C451)),
          SizedBox(width: 4),
          Text('Dueño', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Color(0xFFF5C451))),
        ]),
      );
}

const _textoDueno = 'Es dueño de Caudal: tiene todos los módulos siempre y no se le pueden quitar.';

/// Panel «Moderadores» (solo dueños de Caudal): quién ayuda a moderar y en qué.
class ModeradoresPagina extends StatefulWidget {
  const ModeradoresPagina({super.key, this.social});

  /// Para las pruebas (en la app se usa la sesión de la cuenta).
  final Social? social;

  @override
  State<ModeradoresPagina> createState() => _ModeradoresPaginaState();
}

class _ModeradoresPaginaState extends State<ModeradoresPagina> {
  Social? _social;
  List<Moderador>? _lista;
  Object? _error;

  @override
  void initState() {
    super.initState();
    if (widget.social != null) {
      _social = widget.social;
      _cargar();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _social = socialDe(context);
        _cargar();
      });
    }
  }

  Future<void> _cargar() async {
    final social = _social;
    if (social == null) {
      setState(() => _error = const SinConexion());
      return;
    }
    try {
      final l = await social.moderadoresLista();
      if (mounted) {
        setState(() {
          _lista = l;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _abrirEditor([Moderador? m]) async {
    final social = _social;
    if (social == null) return;
    final nueva = await Navigator.of(context).push<List<Moderador>>(MaterialPageRoute(
      builder: (_) => EditarModeradorPagina(social: social, moderador: m, actuales: _lista ?? const []),
    ));
    if (nueva != null && mounted) setState(() => _lista = nueva);
  }

  @override
  Widget build(BuildContext context) {
    final l = _lista;
    return Scaffold(
      appBar: AppBar(title: const Text('Moderadores', style: estiloTituloBarra)),
      floatingActionButton: l == null
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _abrirEditor(),
              icon: const Icon(Icons.person_add_alt_1_rounded),
              label: const Text('Añadir moderador'),
            ),
      body: _error != null && l == null
          ? errorAmable(_error!, _cargar)
          : l == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _cargar,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.s, Esp.lado, 120),
                    children: [
                      const Padding(
                        padding: EdgeInsets.fromLTRB(4, 0, 4, Esp.m),
                        child: Text(
                          'Elige quién ayuda a moderar Caudal y en qué. Toca a alguien para cambiar sus módulos o quitarle la moderación.',
                          style: estiloSecundario,
                        ),
                      ),
                      if (l.isEmpty)
                        const Vacio(
                          icono: Icons.shield_outlined,
                          titulo: 'Todavía no hay moderadores',
                          texto: 'Pulsa «Añadir moderador», busca la cuenta por su nombre de usuario y elige qué puede moderar.',
                        )
                      else
                        for (final (i, m) in l.indexed)
                          Entrada(indice: i % 6, child: FilaModerador(moderador: m, alTocar: () => _abrirEditor(m))),
                    ],
                  ),
                ),
    );
  }
}

/// Una persona del panel: foto, nombre, @usuario y sus módulos.
class FilaModerador extends StatelessWidget {
  const FilaModerador({super.key, required this.moderador, required this.alTocar});
  final Moderador moderador;
  final VoidCallback alTocar;

  @override
  Widget build(BuildContext context) {
    final m = moderador;
    return Padding(
      padding: const EdgeInsets.only(bottom: Esp.s),
      child: Material(
        color: C.superficie,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: alTocar,
          child: Padding(
            padding: const EdgeInsets.all(Esp.m),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              AvatarPerfil(nombre: m.nombre, fotoUrl: m.fotoUrl, radio: 22),
              const SizedBox(width: Esp.m),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Flexible(
                      child: Text(m.nombre, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
                    ),
                    if (m.dueno) ...[const SizedBox(width: 6), const _EtiquetaDueno()],
                  ]),
                  Text('@${m.usuario}', style: estiloSubTarjeta),
                  const SizedBox(height: 6),
                  Wrap(spacing: 6, runSpacing: 4, children: [for (final c in m.modulos) ChipModulo(clave: c)]),
                ]),
              ),
              const Icon(Icons.chevron_right_rounded, color: C.texto3),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Añadir un moderador ([moderador] `null`) o cambiar sus módulos. Al guardar vuelve con la lista nueva.
class EditarModeradorPagina extends StatefulWidget {
  const EditarModeradorPagina({super.key, required this.social, this.moderador, this.actuales = const []});
  final Social social;
  final Moderador? moderador;

  /// Los moderadores que ya hay (para no empezar de cero si se busca a uno que ya lo es).
  final List<Moderador> actuales;

  @override
  State<EditarModeradorPagina> createState() => _EditarModeradorPaginaState();
}

class _EditarModeradorPaginaState extends State<EditarModeradorPagina> {
  final _campo = TextEditingController();
  Moderador? _quien;
  final Set<String> _modulos = {};
  bool _buscando = false;
  bool _guardando = false;
  String? _avisoBusqueda;
  String? _error;

  bool get _nuevo => widget.moderador == null;
  bool get _dueno => _quien?.dueno ?? false;

  @override
  void initState() {
    super.initState();
    final m = widget.moderador;
    if (m != null) {
      _quien = m;
      _modulos.addAll(m.modulos);
    }
  }

  @override
  void dispose() {
    _campo.dispose();
    super.dispose();
  }

  Future<void> _buscar() async {
    final u = Social.usuarioLimpio(_campo.text);
    if (u.isEmpty) {
      setState(() => _avisoBusqueda = 'Escribe el nombre de usuario de la cuenta.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _buscando = true;
      _avisoBusqueda = null;
      _error = null;
    });
    try {
      final c = await widget.social.buscarPersona(u);
      if (!mounted) return;
      if (c == null) {
        setState(() {
          _quien = null;
          _avisoBusqueda = 'No hay ninguna cuenta con el usuario @$u. Revisa que esté bien escrito.';
        });
        return;
      }
      Moderador? ya;
      for (final m in widget.actuales) {
        if (m.usuario.toLowerCase() == c.usuario.toLowerCase()) ya = m;
      }
      setState(() {
        _quien = ya ?? Moderador(usuario: c.usuario, nombre: c.nombre.isEmpty ? c.usuario : c.nombre, fotoUrl: c.fotoUrl);
        _modulos
          ..clear()
          ..addAll(ya?.modulos ?? const []);
        if (ya != null) _avisoBusqueda = 'Ya es moderador: aquí puedes cambiar sus módulos.';
      });
    } catch (e) {
      if (mounted) setState(() => _avisoBusqueda = Social.error(e));
    } finally {
      if (mounted) setState(() => _buscando = false);
    }
  }

  Future<void> _guardar() async {
    final q = _quien;
    if (q == null || _modulos.isEmpty || _guardando) return;
    setState(() {
      _guardando = true;
      _error = null;
    });
    try {
      final l = await widget.social.moderadorPoner(q.usuario, _modulos.toList());
      if (!mounted) return;
      _avisar(context, _nuevo ? '@${q.usuario} ya es moderador.' : 'Listo: módulos de @${q.usuario} guardados.');
      Navigator.of(context).pop(l);
    } catch (e) {
      if (mounted) setState(() => _error = Social.error(e));
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  Future<void> _quitar() async {
    final q = _quien;
    if (q == null || _guardando) return;
    final si = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: C.superficie2,
        title: Text('¿Quitar a @${q.usuario}?'),
        content: const Text('Dejará de moderar Caudal y perderá todos sus módulos. Puedes volver a nombrarlo cuando quieras.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: C.error, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Quitar moderador'),
          ),
        ],
      ),
    );
    if (si != true || !mounted) return;
    setState(() {
      _guardando = true;
      _error = null;
    });
    try {
      final l = await widget.social.moderadorQuitar(q.usuario);
      if (!mounted) return;
      _avisar(context, '@${q.usuario} ya no es moderador.');
      Navigator.of(context).pop(l);
    } catch (e) {
      if (mounted) setState(() => _error = Social.error(e));
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _quien;
    return Scaffold(
      appBar: AppBar(title: Text(_nuevo ? 'Añadir moderador' : 'Módulos', style: estiloTituloBarra)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.s, Esp.lado, 60),
        children: [
          if (_nuevo) ...[
            const Text('¿A quién?', style: estiloTituloSeccion),
            const SizedBox(height: 6),
            const Text('Escribe su nombre de usuario, tal como aparece en su perfil.', style: estiloSecundario),
            const SizedBox(height: Esp.m),
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _campo,
                  autocorrect: false,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _buscar(),
                  decoration: InputDecoration(
                    prefixText: '@',
                    hintText: 'usuario',
                    filled: true,
                    fillColor: C.superficie,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                  ),
                ),
              ),
              const SizedBox(width: Esp.s),
              FilledButton(
                onPressed: _buscando ? null : _buscar,
                style: FilledButton.styleFrom(shape: const StadiumBorder(), minimumSize: const Size(0, 52)),
                child: _buscando
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('Buscar'),
              ),
            ]),
            if (_avisoBusqueda != null)
              Padding(
                padding: const EdgeInsets.only(top: Esp.s),
                child: Text(_avisoBusqueda!, style: estiloSecundario),
              ),
            const SizedBox(height: Esp.l),
          ],
          if (q != null) ...[
            Container(
              padding: const EdgeInsets.all(Esp.m),
              decoration: BoxDecoration(color: C.superficie, borderRadius: BorderRadius.circular(18)),
              child: Row(children: [
                AvatarPerfil(nombre: q.nombre, fotoUrl: q.fotoUrl, radio: 26),
                const SizedBox(width: Esp.m),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(q.nombre, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800)),
                    Text('@${q.usuario}', style: estiloSubTarjeta),
                  ]),
                ),
                if (q.dueno) const _EtiquetaDueno(),
              ]),
            ),
            const SizedBox(height: Esp.l),
            const Text('Qué puede moderar', style: estiloTituloSeccion),
            const SizedBox(height: 6),
            Text(_dueno ? _textoDueno : 'Activa solo lo que le encargas. Puedes cambiarlo cuando quieras.',
                style: estiloSecundario),
            const SizedBox(height: Esp.s),
            for (final m in ModuloModeracion.vigentes)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Material(
                  color: C.superficie,
                  borderRadius: BorderRadius.circular(16),
                  clipBehavior: Clip.antiAlias,
                  child: SwitchListTile(
                    secondary: Icon(iconoModulo(m.clave), color: C.acento),
                    title: Text(m.nombre, style: const TextStyle(fontWeight: FontWeight.w800)),
                    subtitle: Text(m.descripcion, style: estiloSubTarjeta),
                    value: _dueno || _modulos.contains(m.clave),
                    onChanged: _dueno || _guardando
                        ? null
                        : (v) => setState(() => v ? _modulos.add(m.clave) : _modulos.remove(m.clave)),
                  ),
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: Esp.s),
                child: Text(_error!, style: TextStyle(color: C.error, fontSize: 13.5, fontWeight: FontWeight.w600)),
              ),
            if (!_dueno) ...[
              if (_modulos.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: Esp.s),
                  child: Text('Elige al menos un módulo para guardar.', style: estiloDetalle),
                ),
              const SizedBox(height: Esp.l),
              FilledButton.icon(
                onPressed: _modulos.isEmpty || _guardando ? null : _guardar,
                icon: _guardando
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.check_rounded),
                label: const Text('Guardar'),
                style: FilledButton.styleFrom(shape: const StadiumBorder(), minimumSize: const Size(0, 50)),
              ),
              if (!_nuevo || widget.actuales.any((m) => m.usuario == q.usuario)) ...[
                const SizedBox(height: Esp.s),
                OutlinedButton.icon(
                  onPressed: _guardando ? null : _quitar,
                  icon: const Icon(Icons.person_remove_rounded),
                  label: const Text('Quitar moderador'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFFF9A9A),
                    side: BorderSide(color: C.error.withValues(alpha: 0.6)),
                    shape: const StadiumBorder(),
                    minimumSize: const Size(0, 50),
                  ),
                ),
              ],
            ],
          ],
        ],
      ),
    );
  }
}
