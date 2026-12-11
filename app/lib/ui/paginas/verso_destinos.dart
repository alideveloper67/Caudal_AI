import 'package:flutter/material.dart';

import '../../nucleo/coleccion.dart';
import '../../nucleo/fragmento_chat.dart';
import '../../nucleo/historias.dart';
import '../../nucleo/verso_compartido.dart';
import '../premium/elegir_cancion.dart' show esCancionEnLinea;
import '../servicios.dart';
import 'historias_ui.dart' show CrearHistoriaPagina, CrearHistoriaPaginaState, historiasApiDe;
import 'mensajes_pagina.dart' show chatDe, elegirDestinoChat;

/// Los destinos dentro de Caudal de unos versos: el chat de un amigo y tu historia.
/// (Fuera de la app, la imagen y el texto, los comparte la hoja de «Compartir letra».)

void _aviso(BuildContext context, String t) {
  try {
    Caudal.leer(context).avisar(t);
  } catch (_) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t)));
  }
}

/// Manda los versos al chat de un amigo: la canción sonando desde el verso (un fragmento) con los versos
/// entre comillas. Si el chat no los enseñaría enteros (sin tiempos, o muy largos), van también como texto.
Future<bool> enviarVersoAChat(BuildContext context,
    {required Json pista, required List<String> versos, int? segundo}) async {
  final chat = chatDe(context);
  if (chat == null) {
    _aviso(context, 'Los mensajes necesitan internet y tu cuenta.');
    return false;
  }
  final texto = VersoCompartido.textoChat(versos);
  if (texto.isEmpty) return false;
  final destino = await elegirDestinoChat(context);
  if (destino == null || !context.mounted) return false;
  final enLinea = Fragmento.sePuedeMandar(pista);
  try {
    if (enLinea) {
      final p = VersoCompartido.pistaChat(pista, versos, segundo);
      await chat.enviar(destino.id, texto: texto, pista: p);
      // la tarjeta del fragmento enseña el verso (hasta 160 letras); si no cabe o no hay fragmento, va aparte
      final f = Fragmento.de(p);
      final entero = f != null && f.verso.length >= VersoCompartido.limpios(versos).join(' / ').length;
      if (!entero) await chat.enviar(destino.id, texto: texto);
    } else {
      // una canción del teléfono no suena en otro: va el verso con su título
      final artista = '${pista['artista'] ?? ''}'.trim();
      await chat.enviar(destino.id,
          texto: '$texto\n— ${pista['titulo'] ?? ''}${artista.isEmpty ? '' : ', $artista'}');
    }
    if (context.mounted) _aviso(context, 'Enviado a ${destino.visible}');
    return true;
  } catch (e) {
    if (context.mounted) _aviso(context, 'No se pudo enviar. Revisa tu conexión e inténtalo otra vez.');
    return false;
  }
}

/// Abre el compositor de historias de siempre con la canción, empezando en el verso y con el verso escrito.
Future<Historia?> versoAHistoria(BuildContext context,
    {required Json pista, required List<String> versos, int? segundo}) async {
  if (!esCancionEnLinea(pista)) {
    _aviso(context, 'Esta canción está solo en tu teléfono: en otros teléfonos no sonaría. Elige una del buscador.');
    return null;
  }
  final api = historiasApiDe(context);
  if (api == null) {
    _aviso(context, 'Para subir una historia entra con tu cuenta y conéctate a internet.');
    return null;
  }
  final h = await Navigator.of(context, rootNavigator: true).push<Historia>(MaterialPageRoute(
      builder: (_) => PrecargaHistoria(
            texto: VersoCompartido.textoHistoria(versos),
            segundo: segundo,
            crear: (llave) => CrearHistoriaPagina(key: llave, api: api, pista: VersoCompartido.pistaHistoria(pista)),
          )));
  if (h != null && context.mounted) _aviso(context, 'Tu historia ya está arriba: dura 24 horas.');
  return h;
}

/// Envuelve el compositor y, en cuanto se pinta, le pone el verso y el segundo (sin tocar el compositor).
class PrecargaHistoria extends StatefulWidget {
  const PrecargaHistoria({super.key, required this.texto, required this.crear, this.segundo});
  final String texto;
  final int? segundo;
  final Widget Function(GlobalKey<CrearHistoriaPaginaState> llave) crear;

  @override
  State<PrecargaHistoria> createState() => _PrecargaHistoriaState();
}

class _PrecargaHistoriaState extends State<PrecargaHistoria> {
  final _llave = GlobalKey<CrearHistoriaPaginaState>();
  late final Widget _hijo = widget.crear(_llave);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final e = _llave.currentState;
      if (e == null) return;
      if (widget.texto.isNotEmpty && e.texto.text.isEmpty) e.texto.text = widget.texto;
      final s = widget.segundo;
      if (s != null) {
        // un segundo antes, para que el verso entre ya sonando. ponerInicio marca el inicio como elegido
        // (la letra que llega después ya no lo mueve), pero no hace nada si coincide con el sugerido:
        // se pasa primero por el de al lado para que siempre quede marcado.
        final n = (s - 1).clamp(0, e.maxInicio);
        e.ponerInicio(n == e.maxInicio ? n - 1 : n + 1);
        e.ponerInicio(n);
      }
    });
  }

  @override
  Widget build(BuildContext context) => _hijo;
}
