// El aviso que baja desde arriba con la app abierta, como en WhatsApp: foto, nombre, el mensaje, la hora y
// «Responder» ahí mismo (sin salir de lo que estás viendo). Se va solo a los ~5 s, se descarta deslizando
// hacia arriba y tocarlo abre la conversación. Si llegan varios, enseña el último con «+N».

import 'dart:async';

import 'package:flutter/material.dart';

import '../nucleo/chat.dart';
import '../nucleo/grupos.dart';
import '../nucleo/nube.dart';
import '../nucleo/notificaciones.dart';
import 'paginas/perfil_comun.dart';
import 'servicios.dart';
import 'tema.dart';

/// El aviso de arriba (uno a la vez, sobre todo lo demás).
class AvisoArriba {
  AvisoArriba._();

  static OverlayEntry? _entrada;
  static final ValueNotifier<_Contenido?> _actual = ValueNotifier<_Contenido?>(null);
  static bool _escribiendo = false;

  /// Cuánto se queda si no se toca.
  static const duracion = Duration(seconds: 5);

  /// Muestra [avisos] (el último, con «+N» por los demás). Devuelve false si no hay dónde.
  static bool mostrar(OverlayState capa, Servicios s, List<AvisoApp> avisos) {
    if (avisos.isEmpty) return false;
    final previo = _actual.value;
    if (previo != null && _entrada != null) {
      // ya hay uno: si estás escribiendo, no se cambia (solo sube el «+N»)
      final extra = previo.extra + avisos.length;
      _actual.value = _escribiendo
          ? previo.copia(extra: extra)
          : _Contenido(avisos.last, extra, previo.vez + 1);
      return true;
    }
    _actual.value = _Contenido(avisos.last, avisos.length - 1, 0);
    _entrada = OverlayEntry(builder: (_) => _AvisoArribaVista(s: s, contenido: _actual, alCerrar: _quitar));
    capa.insert(_entrada!);
    return true;
  }

  static void _quitar() {
    _entrada?.remove();
    _entrada = null;
    _actual.value = null;
    _escribiendo = false;
  }
}

class _Contenido {
  const _Contenido(this.aviso, this.extra, this.vez);
  final AvisoApp aviso;

  /// Cuántos avisos más llegaron y no se ven.
  final int extra;

  /// Cambia cuando el aviso se reemplaza por otro (reinicia la cuenta atrás y el campo).
  final int vez;

  _Contenido copia({int? extra}) => _Contenido(aviso, extra ?? this.extra, vez);
}

class _AvisoArribaVista extends StatefulWidget {
  const _AvisoArribaVista({required this.s, required this.contenido, required this.alCerrar});
  final Servicios s;
  final ValueNotifier<_Contenido?> contenido;
  final VoidCallback alCerrar;

  @override
  State<_AvisoArribaVista> createState() => _AvisoArribaVistaState();
}

class _AvisoArribaVistaState extends State<_AvisoArribaVista> with SingleTickerProviderStateMixin {
  late final AnimationController _entrada =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 280));
  final _campo = TextEditingController();
  final _foco = FocusNode();
  Timer? _reloj;
  double _arrastre = 0;
  bool _respondiendo = false;
  bool _enviando = false;
  String _estado = '';
  bool _estadoError = false;
  bool _cerrando = false;
  int _vez = -1;

  @override
  void initState() {
    super.initState();
    widget.contenido.addListener(_cambio);
    _entrada.forward();
    _cambio(reconstruir: false);
  }

  void _cambio({bool reconstruir = true}) {
    final c = widget.contenido.value;
    if (c == null || !mounted) return;
    if (c.vez != _vez) {
      // otro aviso: vuelve a empezar (campo cerrado, cuenta atrás nueva)
      _vez = c.vez;
      _respondiendo = false;
      AvisoArriba._escribiendo = false;
      _estado = '';
      _campo.clear();
      _armarReloj();
    }
    if (reconstruir) setState(() {});
  }

  void _armarReloj([Duration d = AvisoArriba.duracion]) {
    _reloj?.cancel();
    if (_respondiendo || _enviando) return;
    _reloj = Timer(d, _cerrar);
  }

  Future<void> _cerrar() async {
    if (_cerrando || !mounted) return;
    _cerrando = true;
    _reloj?.cancel();
    await _entrada.reverse();
    widget.alCerrar();
  }

  void _abrir(AvisoApp a) {
    unawaited(_cerrar());
    widget.s.abrirEnlace?.call(a.enlace);
  }

  void _empezarRespuesta() {
    setState(() {
      _respondiendo = true;
      _estado = '';
    });
    AvisoArriba._escribiendo = true;
    _reloj?.cancel();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _foco.requestFocus();
    });
  }

  Future<void> _enviar(AvisoApp a) async {
    final texto = _campo.text.trim();
    if (texto.isEmpty || _enviando) return;
    final sesion = widget.s.cuenta.sesion;
    if (sesion == null) {
      setState(() {
        _estado = 'Inicia sesión para responder.';
        _estadoError = true;
      });
      return;
    }
    setState(() {
      _enviando = true;
      _estado = '';
    });
    try {
      if (a.convTipo == 'grupo') {
        await Grupos(sesion).enviar(a.convId, texto: texto);
        unawaited(Grupos(sesion).leido(a.convId));
      } else {
        await Chat(sesion).enviar(a.convId, texto: texto);
        unawaited(Chat(sesion).marcarLeido(a.convId));
      }
      Novedades.pulsoMensajes.value++;
      if (!mounted) return;
      _foco.unfocus();
      setState(() {
        _enviando = false;
        _respondiendo = false;
        _estado = 'Enviado';
        _estadoError = false;
        _campo.clear();
      });
      AvisoArriba._escribiendo = false;
      _armarReloj(const Duration(milliseconds: 1400));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _enviando = false;
        _estado = e is ErrorNube ? e.mensaje : 'No se pudo enviar. Revisa tu conexión y vuelve a probar.';
        _estadoError = true;
      });
    }
  }

  @override
  void dispose() {
    widget.contenido.removeListener(_cambio);
    _reloj?.cancel();
    _entrada.dispose();
    _campo.dispose();
    _foco.dispose();
    super.dispose();
  }

  String _hora(AvisoApp a) {
    final ms = a.ultimo?.ms ?? 0;
    final t = ms > 0 ? DateTime.fromMillisecondsSinceEpoch(ms) : DateTime.now();
    return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.contenido.value;
    if (c == null) return const SizedBox.shrink();
    final a = c.aviso;
    final quieto = MediaQuery.of(context).disableAnimations;
    final deslizar = Tween<Offset>(begin: const Offset(0, -1.3), end: Offset.zero)
        .animate(CurvedAnimation(parent: _entrada, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic));
    final tarjeta = _tarjeta(context, a, c.extra);
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        bottom: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
              child: quieto
                  ? FadeTransition(opacity: _entrada, child: tarjeta)
                  : SlideTransition(position: deslizar, child: tarjeta),
            ),
          ),
        ),
      ),
    );
  }

  /// Los avisos sin persona (Momento Caudal, insignias, duelos por votar, resumen de música nueva) llevan un icono en vez de una inicial.
  Widget? _icono(AvisoApp a) {
    final IconData? i = switch (a.tipo) {
      'momento' => Icons.bolt_rounded,
      'juego' when a.foto.isEmpty && a.usuario.isEmpty => Icons.sports_esports_rounded,
      'musica' when a.foto.isEmpty && a.usuario.isEmpty => Icons.library_music_rounded,
      _ => null,
    };
    if (i == null) return null;
    return CircleAvatar(
      radius: 22,
      backgroundColor: a.tipo == 'momento' ? const Color(0xFFFF5E7E) : C.acento,
      child: Icon(i, color: a.tipo == 'momento' ? Colors.white : C.acentoTexto),
    );
  }

  Widget _tarjeta(BuildContext context, AvisoApp a, int extra) {
    final tema = Theme.of(context).textTheme;
    final cuerpo = a.cuerpo;
    return GestureDetector(
      // deslizar hacia arriba lo descarta
      onVerticalDragStart: (_) => _reloj?.cancel(),
      onVerticalDragUpdate: (d) => setState(() => _arrastre = (_arrastre + d.delta.dy).clamp(-200.0, 24.0)),
      onVerticalDragEnd: (d) {
        if (_arrastre < -36 || (d.primaryVelocity ?? 0) < -350) {
          unawaited(_cerrar());
        } else {
          setState(() => _arrastre = 0);
          _armarReloj();
        }
      },
      child: Transform.translate(
        offset: Offset(0, _arrastre),
        child: Semantics(
          liveRegion: true,
          container: true,
          child: Material(
            color: C.panel,
            elevation: 10,
            shadowColor: Colors.black54,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(color: C.borde),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => _abrir(a),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _icono(a) ?? AvatarPerfil(nombre: a.nombreFoto, fotoUrl: a.foto, radio: 22),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(children: [
                                Expanded(
                                  child: Text(a.cabecera,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: tema.titleSmall?.copyWith(
                                          color: C.texto, fontWeight: FontWeight.w700)),
                                ),
                                if (extra > 0)
                                  Container(
                                    margin: const EdgeInsets.only(left: 6),
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(
                                        color: C.acento, borderRadius: BorderRadius.circular(10)),
                                    child: Text('+$extra',
                                        style: tema.labelSmall?.copyWith(
                                            color: C.acentoTexto, fontWeight: FontWeight.w700)),
                                  ),
                                const SizedBox(width: 6),
                                Text(_hora(a), style: tema.labelSmall?.copyWith(color: C.texto3)),
                              ]),
                              if (cuerpo.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(cuerpo,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: tema.bodyMedium?.copyWith(color: C.texto2)),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (_respondiendo) _campoRespuesta(context, a),
                    if (_estado.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 6, left: 54),
                        child: Text(_estado,
                            style: tema.bodySmall?.copyWith(
                                color: _estadoError ? C.error : C.exito, fontWeight: FontWeight.w600)),
                      ),
                    if (a.respondible && !_respondiendo && _estado != 'Enviado')
                      Padding(
                        padding: const EdgeInsets.only(left: 46),
                        child: TextButton.icon(
                          onPressed: _empezarRespuesta,
                          icon: const Icon(Icons.reply_rounded, size: 18),
                          label: const Text('Responder'),
                          style: TextButton.styleFrom(
                            foregroundColor: C.acento,
                            visualDensity: VisualDensity.compact,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _campoRespuesta(BuildContext context, AvisoApp a) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(children: [
        Expanded(
          child: TextField(
            controller: _campo,
            focusNode: _foco,
            minLines: 1,
            maxLines: 3,
            maxLength: 2000,
            textInputAction: TextInputAction.send,
            textCapitalization: TextCapitalization.sentences,
            enabled: !_enviando,
            onSubmitted: (_) => _enviar(a),
            style: const TextStyle(color: C.texto),
            decoration: InputDecoration(
              hintText: 'Escribe un mensaje',
              counterText: '',
              isDense: true,
              filled: true,
              fillColor: C.superficie2,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
            ),
          ),
        ),
        const SizedBox(width: 6),
        _enviando
            ? const Padding(
                padding: EdgeInsets.all(12),
                child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
              )
            : IconButton(
                tooltip: 'Enviar',
                onPressed: () => _enviar(a),
                icon: Icon(Icons.send_rounded, color: C.acento),
              ),
      ]),
    );
  }
}
