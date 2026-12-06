// Lo social del perfil de un amigo: la compatibilidad musical (porcentaje, por qué y «Ver nuestra lista»)
// y «Escuchando ahora» con el botón para escuchar juntos. Lo mismo en la PC
// (escritorio/descargador/ui/compatibilidad_ui.py).
//
// No hay temporizadores nuevos: «Escuchando ahora» usa EscuchandoAmigos (la misma lista que el chat, que
// se pide como mucho cada 45 s) y se refresca al abrir el perfil o al deslizar para recargar.

import 'dart:async';

import 'package:flutter/material.dart';

import '../nucleo/chat.dart';
import '../nucleo/compatibilidad.dart';
import '../nucleo/escuchando_ahora.dart';
import '../nucleo/nube.dart';
import 'comunes.dart';
import 'paginas/chat_musical_ui.dart' show BarrasSonando, EscuchandoAmigos, escucharCon;
import 'servicios.dart';
import 'tema.dart';

String _errorDe(Object e) =>
    e is ErrorNube ? e.mensaje : 'No se pudo. Revisa tu conexión a internet e inténtalo de nuevo.';

/// «Escuchar con…» desde fuera del chat (perfil, lista de amigos): la invitación va por su chat.
Future<void> escucharConAmigo(BuildContext context, Escuchando e) {
  final sesion = Caudal.leer(context).cuenta.sesion;
  return escucharCon(context, e, mandar: (texto) async {
    if (sesion == null) return;
    final chat = Chat(sesion);
    final id = await chat.abrir(e.id);
    await chat.enviar(id, texto: texto);
  });
}

// ============================================================ compatibilidad

/// La compatibilidad musical con un amigo. Si la nube aún no la tiene, enseña [respaldo] (la afinidad de
/// siempre); si no se puede comparar, lo explica sin jerga.
class TarjetaCompatibilidad extends StatefulWidget {
  const TarjetaCompatibilidad(
      {super.key,
      required this.otro,
      required this.nombre,
      this.color,
      this.respaldo,
      this.cargar,
      this.chat,
      this.conLista = true});

  /// El id de la otra persona.
  final String otro;
  final String nombre;
  final Color? color;
  final Widget? respaldo;

  /// El chat con ella, si se abre desde ahí (para la mezcla de siempre con una base vieja).
  final String? chat;

  /// Con el botón «Ver nuestra lista mezclada» (en la hoja del chat ya hay uno).
  final bool conLista;

  /// Para pruebas: de dónde sale la compatibilidad.
  final Future<Compatibilidad> Function()? cargar;

  @override
  State<TarjetaCompatibilidad> createState() => _TarjetaCompatibilidadState();
}

class _TarjetaCompatibilidadState extends State<TarjetaCompatibilidad> {
  Compatibilidad? _c;
  bool _fallo = false;
  bool _armando = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _cargar());
  }

  Future<void> _cargar() async {
    try {
      final propio = widget.cargar;
      Compatibilidad r;
      if (propio != null) {
        r = await propio();
      } else {
        final s = Caudal.leer(context);
        final sesion = s.cuenta.sesion;
        if (sesion == null || sesion.acceso.isEmpty) throw const SinConexion();
        // mi huella (energía y géneros) se pone al día antes, como mucho cada 12 horas
        await HuellaMusical.actualizar(sesion, s.coleccion);
        r = await ApiCompatibilidad(sesion).con(widget.otro);
      }
      if (mounted) setState(() => _c = r);
    } catch (_) {
      // sin red o con una base sin compatibilidad.sql: la afinidad de siempre
      if (mounted) setState(() => _fallo = true);
    }
  }

  Future<void> _verLista() async {
    final s = Caudal.leer(context);
    final sesion = s.cuenta.sesion;
    if (sesion == null || _armando) return;
    setState(() => _armando = true);
    try {
      final m = await Chat(sesion).mezclaCon(widget.otro, chat: widget.chat);
      if (!mounted) return;
      if (m['permitido'] == false) {
        s.avisar(EnComun(permitido: false, motivo: '${m['motivo'] ?? ''}').explicacion(widget.nombre));
        return;
      }
      final mix = Chat.mixDeMezclaCon(m, widget.nombre, widget.chat ?? widget.otro);
      if ((mix['pistas'] as List).isEmpty) {
        s.avisar('Aún no hay suficiente: escuchen un poco más de música los dos y vuelvan a probar.');
        return;
      }
      s.abrirElemento(context, mix);
    } catch (e) {
      s.avisar(_errorDe(e));
    } finally {
      if (mounted) setState(() => _armando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    if (_fallo) return widget.respaldo ?? const SizedBox.shrink();
    if (c == null) return const SizedBox.shrink();
    final color = widget.color ?? C.acento;
    if (!c.permitido) {
      if (c.motivo != 'ocultas') return widget.respaldo ?? const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.m, Esp.lado, 0),
        child: Row(children: [
          const Icon(Icons.lock_outline_rounded, size: 16, color: C.texto3),
          const SizedBox(width: 6),
          Expanded(child: Text(c.explicacionMotivo(widget.nombre), style: estiloDetalle)),
        ]),
      );
    }
    final pct = c.porcentaje;
    final razones = c.razones(widget.nombre).where((x) => x.isNotEmpty).toList();
    return Padding(
      padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.m, Esp.lado, 0),
      child: Container(
        padding: const EdgeInsets.all(Esp.l),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          gradient: LinearGradient(colors: [color.withValues(alpha: 0.18), C.superficie],
              begin: Alignment.topLeft, end: Alignment.bottomRight),
          border: Border.all(color: color.withValues(alpha: 0.3)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Semantics(
              label: pct == null ? 'Compatibilidad aún sin calcular' : 'Compatibilidad del $pct por ciento',
              excludeSemantics: true,
              child: SizedBox(
                width: 64,
                height: 64,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: (pct ?? 0) / 100),
                  duration: const Duration(milliseconds: 900),
                  curve: Mov.curva,
                  builder: (_, t, _) => Stack(alignment: Alignment.center, children: [
                    SizedBox(
                      width: 64,
                      height: 64,
                      child: CircularProgressIndicator(
                          value: t, strokeWidth: 6, color: color, backgroundColor: C.superficie3),
                    ),
                    Text(pct == null ? '—' : '$pct%', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
                  ]),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Compatibilidad musical', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text(c.frase(widget.nombre), style: estiloSecundario),
              ]),
            ),
          ]),
          if (c.partes.isNotEmpty) ...[
            const SizedBox(height: Esp.m),
            for (final p in c.partes) _BarraParte(parte: p, color: color),
          ],
          if (razones.isNotEmpty) ...[
            const SizedBox(height: Esp.s),
            for (final r in razones)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(Icons.music_note_rounded, size: 14, color: color),
                  ),
                  const SizedBox(width: 6),
                  Expanded(child: Text(r, style: estiloSubTarjeta)),
                ]),
              ),
          ],
          if (pct == null)
            const Padding(
              padding: EdgeInsets.only(top: Esp.s),
              child: Text('Cuando los dos escuchen un poco más de música en Caudal, aquí verán cuánto se parecen.',
                  style: estiloDetalle),
            ),
          if (widget.conLista) ...[
          const SizedBox(height: Esp.m),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _armando ? null : _verLista,
              icon: _armando
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.queue_music_rounded, size: 18),
              label: const Text('Ver nuestra lista mezclada'),
            ),
          ),
          ],
        ]),
      ),
    );
  }
}

class _BarraParte extends StatelessWidget {
  const _BarraParte({required this.parte, required this.color});
  final ParteCompat parte;
  final Color color;

  @override
  Widget build(BuildContext context) => Semantics(
        label: '${parte.nombre}: ${parte.valor} por ciento',
        excludeSemantics: true,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(children: [
            SizedBox(width: 82, child: Text(parte.nombre, style: estiloSubTarjeta)),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: parte.valor / 100,
                  minHeight: 6,
                  backgroundColor: C.superficie3,
                  valueColor: AlwaysStoppedAnimation(color),
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
                width: 38,
                child: Text('${parte.valor}%', textAlign: TextAlign.right, style: estiloDetalle)),
          ]),
        ),
      );
}

// ============================================================ escuchando ahora

/// «Escuchando ahora» en el perfil de un amigo, con «Escuchar con…». Sin nada sonando, no ocupa lugar.
class EscuchandoEnPerfil extends StatefulWidget {
  const EscuchandoEnPerfil({super.key, required this.otro, required this.nombre, this.color, this.fuente});

  final String otro;
  final String nombre;
  final Color? color;

  /// Para pruebas: de dónde sale lo que suena (por defecto, la lista compartida con el chat).
  final EscuchandoAmigos? fuente;

  @override
  State<EscuchandoEnPerfil> createState() => _EscuchandoEnPerfilState();
}

class _EscuchandoEnPerfilState extends State<EscuchandoEnPerfil> {
  EscuchandoAmigos get _fuente => widget.fuente ?? EscuchandoAmigos.i;

  @override
  void initState() {
    super.initState();
    if (widget.fuente == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_fuente.refrescar(Caudal.leer(context).cuenta.sesion));
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Map<String, Escuchando>>(
      valueListenable: _fuente,
      builder: (context, _, _) {
        final e = _fuente.de(widget.otro);
        if (e == null) return const SizedBox.shrink();
        final color = widget.color ?? C.acento;
        return Padding(
          padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.m, Esp.lado, 0),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: () => Caudal.leer(context).hojaPista(context, e.pista),
              child: Container(
                padding: const EdgeInsets.all(Esp.m),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  gradient: LinearGradient(colors: [color.withValues(alpha: 0.22), C.superficie]),
                  border: Border.all(color: color.withValues(alpha: 0.35)),
                ),
                child: Row(children: [
                  Portada(url: '${e.pista['miniatura'] ?? ''}', lado: 56, radio: 10),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        BarrasSonando(color: color, alto: 11),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(e.sala != null ? 'Escuchando ahora en una sala' : 'Escuchando ahora',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: color)),
                        ),
                      ]),
                      const SizedBox(height: 2),
                      Text(e.titulo, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                      if (e.artista.isNotEmpty)
                        Text(e.artista, maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloSecundario),
                    ]),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonalIcon(
                    onPressed: () => escucharConAmigo(context, e),
                    icon: const Icon(Icons.headphones_rounded, size: 18),
                    label: Text(e.sala != null ? 'Unirme' : 'Escuchar juntos'),
                  ),
                ]),
              ),
            ),
          ),
        );
      },
    );
  }
}
