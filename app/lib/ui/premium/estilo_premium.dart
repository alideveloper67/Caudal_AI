// El estilo de las opciones de donador: sobrio y elegante, con las superficies del tema
// (nada de dorados). Superficie [C.superficie], borde fino [C.borde], un acento discreto
// ([C.acento]) solo en los íconos y en lo elegido, íconos lineales y buena tipografía.
//
// Las piezas:
//  - [TarjetaPremium]: la caja (superficie + borde fino + esquinas de 16), tocable si hace falta.
//  - [GrupoPremium]: varias [OpcionPremium] dentro de una tarjeta, con separadores finos.
//  - [OpcionPremium]: una opción con ícono, título claro, descripción corta, vista previa y final.
//  - [IconoPremium]: el ícono lineal en su cuadrito.
//  - [SelloPremium]: la etiqueta pequeña («Donadores», «Activo»...).
//  - [AvisoPremium]: una franja con un ícono y un texto (estado de los beneficios, avisos).
//  - [EncabezadoPremium]: título de sección con su explicación.
//  - [ExclusivoPremium]: la pantalla de «esto es para donadores» (qué hace y cómo conseguirlo).

import 'package:flutter/material.dart';

import '../tema.dart';

/// Medidas y colores comunes (siempre del tema: cambian con el acento elegido).
abstract final class EstiloPremium {
  static const double radio = 16;
  static const double radioIcono = 12;
  static const double ladoIcono = 40;
  static Color get superficie => C.superficie;
  static Color get superficieAlta => C.superficie2;
  static Color get borde => C.borde;
  static Color get acento => C.acento;

  static const titulo = TextStyle(fontSize: 15, fontWeight: FontWeight.w700, height: 1.25, letterSpacing: -0.1);
  static const descripcion = TextStyle(fontSize: 13, color: C.texto2, height: 1.35);
  static const seccion = TextStyle(fontSize: 17, fontWeight: FontWeight.w800, letterSpacing: -0.2, height: 1.2);
  static const etiqueta = TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.4, color: C.texto2, height: 1.1);
}

/// La caja de las opciones: superficie del tema, borde fino y esquinas suaves.
class TarjetaPremium extends StatelessWidget {
  const TarjetaPremium({super.key, required this.child, this.padding = const EdgeInsets.all(Esp.l), this.alTocar, this.resaltada = false});
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? alTocar;

  /// Con el borde del acento (lo elegido o lo activo).
  final bool resaltada;

  @override
  Widget build(BuildContext context) {
    final forma = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(EstiloPremium.radio),
      side: BorderSide(color: resaltada ? C.acento.withValues(alpha: 0.55) : C.borde, width: 1),
    );
    return Material(
      color: EstiloPremium.superficie,
      shape: forma,
      clipBehavior: Clip.antiAlias,
      child: alTocar == null ? Padding(padding: padding, child: child) : InkWell(onTap: alTocar, child: Padding(padding: padding, child: child)),
    );
  }
}

/// Varias opciones juntas en una sola tarjeta, separadas por líneas finas.
class GrupoPremium extends StatelessWidget {
  const GrupoPremium({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => TarjetaPremium(
        padding: EdgeInsets.zero,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) Divider(height: 1, thickness: 1, indent: Esp.l + EstiloPremium.ladoIcono + Esp.m, color: C.borde),
            children[i],
          ],
        ]),
      );
}

/// El ícono lineal de una opción, en un cuadrito sobrio.
class IconoPremium extends StatelessWidget {
  const IconoPremium(this.icono, {super.key, this.apagado = false});
  final IconData icono;

  /// Gris en vez del acento (lo que todavía no se tiene).
  final bool apagado;

  @override
  Widget build(BuildContext context) => Container(
        width: EstiloPremium.ladoIcono,
        height: EstiloPremium.ladoIcono,
        decoration: BoxDecoration(
          color: EstiloPremium.superficieAlta,
          borderRadius: BorderRadius.circular(EstiloPremium.radioIcono),
          border: Border.all(color: C.borde),
        ),
        child: Icon(icono, size: 20, color: apagado ? C.texto2 : C.acento),
      );
}

/// Una etiqueta pequeña y discreta: «Donadores», «Activo», «Prueba».
class SelloPremium extends StatelessWidget {
  const SelloPremium(this.texto, {super.key, this.icono, this.acento = false});
  final String texto;
  final IconData? icono;

  /// Con el color del acento (para «Activo»).
  final bool acento;

  @override
  Widget build(BuildContext context) {
    final color = acento ? C.acento : C.texto2;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: acento ? C.acento.withValues(alpha: 0.45) : C.borde),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icono != null) ...[Icon(icono, size: 12, color: color), const SizedBox(width: 4)],
        Text(texto, style: EstiloPremium.etiqueta.copyWith(color: color)),
      ]),
    );
  }
}

/// Una opción de donador: ícono, título claro, qué hace (corto), una vista previa opcional y
/// lo que va al final (flecha, candado, interruptor).
class OpcionPremium extends StatelessWidget {
  const OpcionPremium({
    super.key,
    required this.icono,
    required this.titulo,
    required this.descripcion,
    this.previa,
    this.extremo,
    this.alTocar,
    this.apagada = false,
    this.debajo,
  });

  final IconData icono;
  final String titulo, descripcion;

  /// Una vista previa pequeña a la derecha del texto (p. ej. una miniatura).
  final Widget? previa;

  /// Lo del final: flecha, candado, interruptor... (por defecto, una flecha si se puede tocar).
  final Widget? extremo;
  final VoidCallback? alTocar;

  /// El ícono en gris (opción que todavía no se tiene).
  final bool apagada;

  /// Algo bajo el texto (un botón pequeño, por ejemplo), alineado con el título.
  final Widget? debajo;

  @override
  Widget build(BuildContext context) {
    final fin = extremo ?? (alTocar == null ? null : const Icon(Icons.chevron_right_rounded, color: C.texto3));
    final cuerpo = Padding(
      padding: const EdgeInsets.fromLTRB(Esp.l, 14, Esp.m, 14),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        IconoPremium(icono, apagado: apagada),
        const SizedBox(width: Esp.m),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(titulo, style: EstiloPremium.titulo),
              const SizedBox(height: 3),
              Text(descripcion, style: EstiloPremium.descripcion),
              ?debajo,
            ]),
          ),
        ),
        if (previa != null) ...[const SizedBox(width: Esp.m), previa!],
        if (fin != null) ...[
          const SizedBox(width: Esp.xs),
          SizedBox(height: EstiloPremium.ladoIcono, child: Center(child: fin)),
        ],
      ]),
    );
    return Semantics(
      button: alTocar != null,
      child: alTocar == null ? cuerpo : InkWell(onTap: alTocar, child: cuerpo),
    );
  }
}

/// Una franja con ícono y texto: el estado de los beneficios o un aviso.
class AvisoPremium extends StatelessWidget {
  const AvisoPremium({super.key, required this.icono, required this.texto, this.detalle, this.acciones, this.resaltado = false});
  final IconData icono;
  final String texto;
  final String? detalle;
  final List<Widget>? acciones;

  /// Con el borde del acento (beneficios activos).
  final bool resaltado;

  @override
  Widget build(BuildContext context) => TarjetaPremium(
        resaltada: resaltado,
        padding: const EdgeInsets.all(Esp.m),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(padding: const EdgeInsets.only(top: 1), child: Icon(icono, size: 20, color: resaltado ? C.acento : C.texto2)),
            const SizedBox(width: Esp.m),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(texto, style: EstiloPremium.titulo),
                if (detalle != null) ...[const SizedBox(height: 4), Text(detalle!, style: EstiloPremium.descripcion)],
              ]),
            ),
          ]),
          if (acciones != null && acciones!.isNotEmpty) ...[
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.only(left: 32),
              child: Wrap(spacing: Esp.s, runSpacing: Esp.xs, children: acciones!),
            ),
          ],
        ]),
      );
}

/// Título de una sección con su explicación corta.
class EncabezadoPremium extends StatelessWidget {
  const EncabezadoPremium(this.titulo, {super.key, this.descripcion});
  final String titulo;
  final String? descripcion;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: Esp.s),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(titulo, style: EstiloPremium.seccion),
          if (descripcion != null) ...[const SizedBox(height: 4), Text(descripcion!, style: EstiloPremium.descripcion)],
        ]),
      );
}

/// La pantalla de una función exclusiva para quien todavía no la tiene: qué hace y cómo conseguirla.
class ExclusivoPremium extends StatelessWidget {
  const ExclusivoPremium({super.key, required this.icono, required this.titulo, required this.texto, required this.accion});
  final IconData icono;
  final String titulo, texto;
  final Widget accion;

  @override
  Widget build(BuildContext context) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(Esp.xl),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: TarjetaPremium(
              padding: const EdgeInsets.fromLTRB(Esp.xl, Esp.xl, Esp.xl, Esp.l),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: EstiloPremium.superficieAlta,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: C.borde),
                  ),
                  child: Icon(icono, size: 26, color: C.acento),
                ),
                const SizedBox(height: Esp.l),
                Text(titulo,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: -0.3, height: 1.2)),
                const SizedBox(height: Esp.s),
                Text(texto, textAlign: TextAlign.center, style: EstiloPremium.descripcion.copyWith(fontSize: 14, height: 1.4)),
                const SizedBox(height: Esp.l),
                accion,
              ]),
            ),
          ),
        ),
      );
}
