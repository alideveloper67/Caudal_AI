// Lo que pasa al tocar un aviso social (notificación de Android o el aviso de abajo con la app abierta):
// se abre la pantalla justa. Los enlaces son caudal://aviso?ir=... (los arma FuenteSondeo.kt).

import 'dart:async';

import 'package:flutter/material.dart';

import '../nucleo/chat.dart';
import '../nucleo/grupos.dart';
import '../nucleo/notificaciones.dart';
import 'paginas/amigos_pagina.dart';
import 'paginas/grupos_pagina.dart';
import 'paginas/mensajes_pagina.dart';
import 'paginas/notificaciones_pagina.dart';
import 'paginas/perfil_pagina.dart';
import 'servicios.dart';

/// La página a la que lleva un aviso. Con red: el chat o el grupo exacto; si no se encuentra, la lista.
Future<Widget?> paginaDeAviso(Servicios s, DestinoAviso d) async {
  final sesion = s.cuenta.sesion;
  switch (d.ir) {
    case 'chat':
      final id = d.datos['chat'];
      if (sesion != null && id != null) {
        try {
          for (final c in await Chat(sesion).misChats()) {
            if (c.id == id) return ConversacionPagina(chat: c);
          }
        } catch (_) {}
      }
      return const MensajesPagina();
    case 'solicitudes':
      return const AmigosPagina(pestana: 0);
    case 'perfil':
    case 'mural':
      return const PerfilPagina();
    case 'grupo':
      final id = d.datos['id'];
      if (sesion != null && sesion.acceso.isNotEmpty && id != null) {
        try {
          final g = await Grupos(sesion).ver(id);
          if (g != null) return GrupoPagina(grupo: g);
        } catch (_) {}
      }
      return const MensajesPagina();
    case 'ajustes':
      return const NotificacionesPagina();
  }
  return null;
}

Future<void> abrirDestinoAviso(NavigatorState nav, Servicios s, DestinoAviso d) async {
  final p = await paginaDeAviso(s, d);
  if (p != null && nav.mounted) unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => p)));
}

/// Con la app a la vista: un aviso abajo con «Ver» (el último, si llegan varios a la vez).
bool mostrarAvisosEnApp(Servicios s, List<AvisoApp> avisos) {
  if (avisos.isEmpty || s.mensajero.currentState == null) return false;
  final a = avisos.last;
  final extra = avisos.length > 1 ? ' (+${avisos.length - 1})' : '';
  s.avisar('${a.linea}$extra', etiqueta: 'Ver', deshacer: () => s.abrirEnlace?.call(a.enlace));
  return true;
}
