import 'package:flutter/material.dart';

import '../../nucleo/chat.dart';
import '../../nucleo/grupos.dart';
import '../../nucleo/nube.dart';
import '../servicios.dart';
import '../tema.dart';
import 'perfil_comun.dart';

/// «Visto» en los mensajes (supabase/visto_mensajes.sql): el check de «Enviado» y el doble check de
/// «Visto», la línea bajo tu último mensaje, la hoja «Info del mensaje» de los grupos y el interruptor
/// «Confirmaciones de lectura».

String _hh(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// «Visto 14:32», «Visto ayer a las 14:32», «Visto el lunes a las 9:05» o «Visto el 3/12 a las 9:05».
String textoVisto(DateTime t, {DateTime? ahora}) {
  final hoy = ahora ?? DateTime.now();
  final dia = DateTime(t.year, t.month, t.day);
  final dias = DateTime(hoy.year, hoy.month, hoy.day).difference(dia).inDays;
  if (dias <= 0) return 'Visto ${_hh(t)}';
  if (dias == 1) return 'Visto ayer a las ${_hh(t)}';
  if (dias < 7) {
    const nombres = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'];
    return 'Visto el ${nombres[t.weekday - 1]} a las ${_hh(t)}';
  }
  return 'Visto el ${t.day}/${t.month} a las ${_hh(t)}';
}

/// Lo mismo sin la palabra «Visto» (para la lista de la hoja de grupos): «14:32», «ayer, 14:32»…
String cuandoCorto(DateTime t, {DateTime? ahora}) {
  final s = textoVisto(t, ahora: ahora).replaceFirst('Visto ', '');
  return s.replaceFirst(' a las ', ', ');
}

/// Un check (enviado) o dos (visto).
class MarcaVisto extends StatelessWidget {
  const MarcaVisto({super.key, required this.visto, required this.color, this.tamano = 14});
  final bool visto;
  final Color color;
  final double tamano;

  @override
  Widget build(BuildContext context) => Semantics(
        label: visto ? 'Visto' : 'Enviado',
        child: AnimatedSwitcher(
          duration: Mov.normal,
          transitionBuilder: (h, a) => ScaleTransition(scale: a, child: FadeTransition(opacity: a, child: h)),
          child: Icon(visto ? Icons.done_all_rounded : Icons.done_rounded,
              key: ValueKey(visto), size: tamano, color: color),
        ),
      );
}

/// La línea bajo tu último mensaje: «✓ Enviado» o «✓✓ Visto 14:32» (en el color de acento). Cambia sola,
/// con una transición suave, cuando la otra persona abre el chat.
class LineaVisto extends StatelessWidget {
  const LineaVisto({super.key, required this.visto, this.cuando, this.alTocar});
  final bool visto;
  final DateTime? cuando;
  final VoidCallback? alTocar;

  @override
  Widget build(BuildContext context) {
    final color = visto ? C.acento : C.texto3;
    final texto = visto ? (cuando == null ? 'Visto' : textoVisto(cuando!)) : 'Enviado';
    final fila = Row(mainAxisSize: MainAxisSize.min, children: [
      MarcaVisto(visto: visto, color: color, tamano: 15),
      const SizedBox(width: 4),
      Text(texto, style: TextStyle(fontSize: 11.5, color: color, fontWeight: visto ? FontWeight.w700 : FontWeight.w500)),
    ]);
    return Align(
      alignment: Alignment.centerRight,
      child: Padding(
        padding: const EdgeInsets.only(top: 1, bottom: 4, right: 4),
        child: AnimatedSwitcher(
          duration: Mov.normal,
          switchInCurve: Mov.curva,
          child: KeyedSubtree(
            key: ValueKey(texto),
            child: alTocar == null ? fila : InkWell(borderRadius: BorderRadius.circular(8), onTap: alTocar, child: fila),
          ),
        ),
      ),
    );
  }
}

// ============================================================ grupos: «Info del mensaje»

/// Hoja «Info del mensaje»: quién vio tu mensaje del grupo (y cuándo) y a quién le falta.
Future<void> hojaInfoMensajeGrupo(BuildContext context, {required Grupos api, required MensajeGrupo mensaje}) =>
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: C.superficie,
      builder: (_) => HojaInfoMensaje(cargar: () => api.infoMensaje(mensaje.id), mensaje: mensaje),
    );

class HojaInfoMensaje extends StatefulWidget {
  const HojaInfoMensaje({super.key, required this.cargar, required this.mensaje});
  final Future<InfoMensajeGrupo> Function() cargar;
  final MensajeGrupo mensaje;

  @override
  State<HojaInfoMensaje> createState() => _HojaInfoMensajeState();
}

class _HojaInfoMensajeState extends State<HojaInfoMensaje> {
  InfoMensajeGrupo? _info;
  String? _fallo;

  @override
  void initState() {
    super.initState();
    _pedir();
  }

  Future<void> _pedir() async {
    setState(() => _fallo = null);
    try {
      final r = await widget.cargar();
      if (mounted) setState(() => _info = r);
    } catch (e) {
      if (mounted) {
        setState(() => _fallo = e is ErrorNube && e is! SinConexion
            ? 'Todavía no se puede ver quién leyó tus mensajes. Prueba más tarde.'
            : 'No se pudo conectar. Revisa tu internet y vuelve a probar.');
      }
    }
  }

  String get _resumen {
    final m = widget.mensaje;
    if (m.audio != null) return '🎤 Nota de voz';
    if (m.pista != null) return '♪ ${m.pista!['titulo'] ?? 'Una canción'}';
    return m.texto;
  }

  Widget _seccion(String titulo, IconData icono, Color color) => Padding(
        padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.l, Esp.lado, Esp.xs),
        child: Row(children: [
          Icon(icono, size: 18, color: color),
          const SizedBox(width: 8),
          Text(titulo, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: color)),
        ]),
      );

  Widget _persona(Autor a, {DateTime? cuando}) => ListTile(
        dense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: Esp.lado),
        leading: AvatarPerfil(nombre: a.visible, fotoUrl: a.fotoUrl, userId: a.id, radio: 18),
        title: Text(a.visible, maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloTituloFila),
        subtitle: a.usuario.isEmpty ? null : Text('@${a.usuario}', style: estiloDetalle),
        trailing: cuando == null ? null : Text(cuandoCorto(cuando), style: estiloDetalle),
        onTap: a.usuario.isEmpty ? null : () => abrirPerfil(context, a.usuario),
      );

  @override
  Widget build(BuildContext context) {
    final info = _info;
    final alto = MediaQuery.sizeOf(context).height * 0.72;
    Widget cuerpo;
    if (_fallo != null) {
      cuerpo = Padding(
        padding: const EdgeInsets.all(Esp.xl),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_fallo!, textAlign: TextAlign.center, style: estiloSecundario),
          const SizedBox(height: Esp.m),
          OutlinedButton.icon(onPressed: _pedir, icon: const Icon(Icons.refresh_rounded), label: const Text('Reintentar')),
        ]),
      );
    } else if (info == null) {
      cuerpo = const Padding(padding: EdgeInsets.all(Esp.xxl), child: Center(child: CircularProgressIndicator()));
    } else if (info.total == 0) {
      cuerpo = const Padding(
        padding: EdgeInsets.all(Esp.xl),
        child: Text('Cuando lo mandaste no había nadie más en el grupo.', textAlign: TextAlign.center, style: estiloSecundario),
      );
    } else {
      cuerpo = Flexible(
        child: ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: Esp.l), children: [
          _seccion(info.vistos.isEmpty ? 'Nadie lo ha visto todavía' : 'Visto por ${info.vistos.length}',
              Icons.done_all_rounded, info.vistos.isEmpty ? C.texto3 : C.acento),
          for (final (a, cuando) in info.vistos) _persona(a, cuando: cuando),
          if (info.faltan.isNotEmpty) ...[
            _seccion('Aún no lo ven (${info.faltan.length})', Icons.done_rounded, C.texto2),
            for (final a in info.faltan) _persona(a),
          ],
        ]),
      );
    }
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: alto),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: Esp.lado),
            child: Text('Info del mensaje', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
          ),
          const SizedBox(height: Esp.s),
          // el mensaje, como una burbuja pequeña
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Esp.lado),
            child: Align(
              alignment: Alignment.centerRight,
              child: Container(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                decoration: BoxDecoration(
                  color: C.acento,
                  borderRadius: const BorderRadius.only(topLeft: Radius.circular(16), topRight: Radius.circular(16),
                      bottomLeft: Radius.circular(16), bottomRight: Radius.circular(4)),
                ),
                child: Text(_resumen, maxLines: 3, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: C.acentoTexto, fontSize: 14.5, height: 1.3)),
              ),
            ),
          ),
          cuerpo,
        ]),
      ),
    );
  }
}

// ============================================================ ajuste «Confirmaciones de lectura»

/// «Confirmaciones de lectura» (encendidas por defecto). Como en WhatsApp: si las apagas, nadie ve si
/// leíste sus mensajes y tú tampoco ves si leyeron los tuyos (en los grupos se cuenta siempre).
/// Con una base sin visto_mensajes.sql no aparece.
class InterruptorConfirmacionesLectura extends StatefulWidget {
  const InterruptorConfirmacionesLectura({super.key, this.chat});

  /// Para pruebas: de dónde se lee y se guarda.
  final Chat? chat;

  @override
  State<InterruptorConfirmacionesLectura> createState() => _InterruptorConfirmacionesLecturaState();
}

class _InterruptorConfirmacionesLecturaState extends State<InterruptorConfirmacionesLectura> {
  bool? _valor;
  bool _ocupado = false;
  Chat? _chat;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _cargar());
  }

  Future<void> _cargar() async {
    _chat = widget.chat;
    if (_chat == null) {
      final s = Caudal.leer(context).cuenta.sesion;
      if (s == null || s.acceso.isEmpty) return;
      _chat = Chat(s);
    }
    try {
      final v = await _chat!.ajusteConfirmaciones();
      if (mounted) setState(() => _valor = v);
    } catch (_) {
      // sin conexión o con una base sin visto_mensajes.sql: el interruptor no aparece
    }
  }

  Future<void> _cambiar(bool v) async {
    final chat = _chat;
    if (chat == null || _ocupado) return;
    setState(() {
      _ocupado = true;
      _valor = v;
    });
    try {
      final r = await chat.ajustarConfirmaciones(v);
      if (mounted) setState(() => _valor = r);
    } catch (e) {
      if (mounted) {
        setState(() => _valor = !v);
        Caudal.leer(context).avisar(e is ErrorNube && e is! SinConexion
            ? e.mensaje
            : 'No se pudo guardar ese ajuste. Revisa tu conexión a internet.');
      }
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = _valor;
    if (v == null) return const SizedBox.shrink();
    // Material (no Container con color): así el toque del interruptor se ve encima del fondo
    return Padding(
      padding: const EdgeInsets.only(bottom: Esp.s),
      child: Material(
        color: C.superficie,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: SwitchListTile(
          value: v,
          onChanged: _ocupado ? null : _cambiar,
          secondary: Icon(Icons.done_all_rounded, color: v ? C.acento : C.texto3),
          title: const Text('Confirmaciones de lectura', style: TextStyle(fontWeight: FontWeight.w700)),
          subtitle: const Text(
              'Tus amigos ven «Visto» cuando lees sus mensajes. Si lo apagas, nadie sabrá cuándo los leíste y tú '
              'tampoco verás si leyeron los tuyos. En los grupos siempre se cuenta quién vio cada mensaje.',
              style: estiloSecundario),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
      ),
    );
  }
}
