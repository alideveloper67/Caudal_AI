import 'package:flutter/material.dart';

import '../paginas/donar.dart';
import 'estilo_premium.dart';

/// El tono dorado de antes. Ya no se usa en las opciones de donador (ver [EstiloPremium]);
/// queda solo para lo que distingue a un fundador en la pared y como valor por defecto.
const oroDonador = Color(0xFFFFC857);

/// Lo que ven quienes todavía no son donadores en una función exclusiva: qué hace y cómo
/// conseguirla. Nunca bloquea nada que ya tenían.
class CandadoDonador extends StatelessWidget {
  const CandadoDonador({super.key, required this.icono, required this.titulo, required this.texto});

  final IconData icono;
  final String titulo;
  final String texto;

  @override
  Widget build(BuildContext context) => ExclusivoPremium(icono: icono, titulo: titulo, texto: texto, accion: const AvisoDonar());
}
