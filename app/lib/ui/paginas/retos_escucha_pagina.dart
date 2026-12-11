import 'package:flutter/material.dart';

import '../../nucleo/juegos_musicales.dart';
import '../../nucleo/mixes.dart' show Escucha, Historial;
import '../../nucleo/resumen_semanal.dart' show ResumenSemanal;
import '../servicios.dart';
import '../tema.dart';
import 'jugar_pagina.dart';

/// «Retos de escucha»: los 4 retos de la semana con su barra. El progreso lo cuenta Caudal con lo que ya
/// guarda de lo que escuchas; la barra se adelanta con lo de este teléfono y el reto se confirma cuando
/// tus escuchas llegan a tu cuenta.

class RetosEscuchaPagina extends StatefulWidget {
  const RetosEscuchaPagina({super.key, this.api, this.historial, this.ahora});

  /// Para las pruebas (en la app: la sesión de la cuenta y el historial del teléfono).
  final JuegosApi? api;
  final Future<List<Escucha>> Function(DateTime desde)? historial;
  final DateTime? ahora;

  @override
  State<RetosEscuchaPagina> createState() => _RetosEscuchaPaginaState();
}

class _RetosEscuchaPaginaState extends State<RetosEscuchaPagina> {
  JuegosApi? _api;
  bool _listo = false;
  SemanaRetos? _s;
  bool _cargando = true;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_listo) return;
    _listo = true;
    _api = widget.api ?? juegosApiDe(context);
    Future.microtask(_cargar);
  }

  Future<Map<String, int>> _local() async {
    final ahora = widget.ahora ?? DateTime.now();
    final lunes = ResumenSemanal.lunesDe(ahora);
    final desde = lunes.subtract(const Duration(days: 120));
    try {
      final h = widget.historial != null
          ? await widget.historial!(desde)
          : await Historial.leer(Caudal.leer(context).coleccion, desde: desde);
      return progresoLocalRetos(h, lunes);
    } catch (_) {
      return const {};
    }
  }

  Future<void> _cargar() async {
    final api = _api;
    if (api == null) {
      if (mounted) setState(() => _cargando = false);
      return;
    }
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      final local = _local();
      final s = await api.retos();
      final l = await local;
      if (mounted) setState(() => _s = s?.conLocal(l));
    } catch (e) {
      if (mounted) setState(() => _error = mensajeErrorJuego(e));
    }
    if (mounted) setState(() => _cargando = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: C.fondo,
        appBar: AppBar(title: const Text('Retos de escucha'), backgroundColor: C.fondo),
        body: _cuerpo(),
      );

  Widget _cuerpo() {
    if (_api == null && !_cargando) {
      return const Center(child: Padding(padding: EdgeInsets.all(Esp.xl),
          child: Text('Entra con tu cuenta para ver tus retos.', style: estiloSecundario)));
    }
    final s = _s;
    if (s == null) {
      if (_cargando) return const Center(child: CircularProgressIndicator());
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(Esp.xl),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(_error ?? 'No pudimos abrir tus retos.', textAlign: TextAlign.center, style: estiloSecundario),
            TextButton(onPressed: _cargar, child: const Text('Reintentar')),
          ]),
        ),
      );
    }
    final porConfirmar = s.retos.any((r) => r.porConfirmar);
    return RefreshIndicator(
      onRefresh: _cargar,
      child: ListView(padding: const EdgeInsets.fromLTRB(Esp.lado, Esp.xs, Esp.lado, 48), children: [
        _Cabecera(semana: s),
        const SizedBox(height: Esp.xl),
        for (final r in s.retos) ...[_TarjetaReto(reto: r), const SizedBox(height: Esp.m)],
        if (porConfirmar)
          const Padding(
            padding: EdgeInsets.only(top: Esp.s),
            child: Text('Lo marcado «Casi tuyo» ya lo lograste en este teléfono: se confirma en cuanto tus escuchas '
                'lleguen a tu cuenta (con internet, en unos minutos).', style: estiloDetalle),
          ),
        const SizedBox(height: Esp.l),
        const Text('Cuentan las canciones que suenan al menos un rato con tu cuenta abierta. Cada lunes llegan retos nuevos.',
            style: estiloDetalle),
      ]),
    );
  }
}

class _Cabecera extends StatelessWidget {
  const _Cabecera({required this.semana});
  final SemanaRetos semana;

  @override
  Widget build(BuildContext context) {
    final s = semana;
    final total = s.retos.length;
    return Container(
      padding: const EdgeInsets.all(Esp.l),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: const LinearGradient(colors: [ColorJuego.retosHondo, Color(0xFF0B1E2A)],
            begin: Alignment.topLeft, end: Alignment.bottomRight),
      ),
      child: Row(children: [
        SizedBox(
          width: 74,
          height: 74,
          child: Stack(alignment: Alignment.center, children: [
            SizedBox(
              width: 74,
              height: 74,
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: total == 0 ? 0 : s.hechos / total),
                duration: Mov.entrada,
                curve: Mov.curvaEntrada,
                builder: (_, v, _) => CircularProgressIndicator(
                  value: v,
                  strokeWidth: 7,
                  strokeCap: StrokeCap.round,
                  color: ColorJuego.retos,
                  backgroundColor: ColorJuego.retos.withValues(alpha: 0.18),
                ),
              ),
            ),
            Text('${s.hechos}/$total', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
          ]),
        ),
        const SizedBox(width: Esp.l),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s.completa ? '¡Semana completa!' : 'Semana del ${fechaCorta(s.semana)}',
                style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900, letterSpacing: -0.3)),
            const SizedBox(height: 4),
            Text(
                [
                  if (s.fin != null) textoQueda(s.fin),
                  if (s.semanasCompletas > 0)
                    s.semanasCompletas == 1 ? '1 semana completa' : '${s.semanasCompletas} semanas completas',
                ].join(' · '),
                style: estiloSecundario),
            if (!s.completa) ...[
              const SizedBox(height: 4),
              const Text('Complétalos todos y gana la insignia «Semana completa».', style: estiloDetalle),
            ],
          ]),
        ),
      ]),
    );
  }
}

IconData _iconoReto(String clave) => switch (clave) {
      'generos' => Icons.explore_rounded,
      'artistas_nuevos' => Icons.person_search_rounded,
      'disco' => Icons.album_rounded,
      'dias' => Icons.calendar_month_rounded,
      'canciones' => Icons.directions_run_rounded,
      'compartir' => Icons.send_rounded,
      'me_gusta' => Icons.favorite_rounded,
      'adivina' => Icons.hearing_rounded,
      'duelos' => Icons.how_to_vote_rounded,
      _ => Icons.flag_rounded,
    };

class _TarjetaReto extends StatelessWidget {
  const _TarjetaReto({required this.reto});
  final RetoEscucha reto;

  @override
  Widget build(BuildContext context) {
    final r = reto;
    final color = r.hecho ? ColorJuego.retos : (r.porConfirmar ? const Color(0xFFB8F5D2) : ColorJuego.retos);
    return Semantics(
      label: '${r.titulo}: ${r.mostrado} de ${r.meta}${r.hecho ? ', completado' : ''}',
      child: Container(
        padding: const EdgeInsets.all(Esp.l),
        decoration: BoxDecoration(
          color: r.hecho ? ColorJuego.retos.withValues(alpha: 0.12) : C.superficie,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: r.hecho ? ColorJuego.retos.withValues(alpha: 0.6) : C.borde),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: ColorJuego.retos.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(12)),
              child: Icon(_iconoReto(r.clave), color: ColorJuego.retos),
            ),
            const SizedBox(width: Esp.m),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(r.titulo, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
                Text(r.detalle, style: estiloSecundario),
              ]),
            ),
            if (r.hecho)
              const Icon(Icons.check_circle_rounded, color: ColorJuego.retos)
            else if (r.porConfirmar)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(color: color.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(20)),
                child: Text('Casi tuyo', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: color)),
              ),
          ]),
          const SizedBox(height: Esp.m),
          Row(children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: r.fraccion),
                  duration: Mov.entrada,
                  curve: Mov.curvaEntrada,
                  builder: (_, v, _) => LinearProgressIndicator(
                    value: v,
                    minHeight: 10,
                    color: color,
                    backgroundColor: C.superficie3,
                  ),
                ),
              ),
            ),
            const SizedBox(width: Esp.m),
            Text('${r.mostrado} de ${r.meta}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
          ]),
        ]),
      ),
    );
  }
}
