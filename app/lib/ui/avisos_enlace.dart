// Lo que pasa al tocar un aviso social (notificación de Android o el aviso de arriba con la app abierta):
// se abre la pantalla justa. Los enlaces son caudal://aviso?ir=... (los arma FuenteSondeo.kt).

import 'dart:async';

import 'package:flutter/material.dart';

import '../nucleo/chat.dart';
import '../nucleo/grupos.dart';
import '../nucleo/notificaciones.dart';
import 'aviso_arriba.dart';
import 'momento_ui.dart';
import 'paginas/adivina_pagina.dart';
import 'paginas/amigos_pagina.dart';
import 'paginas/duelos_pagina.dart';
import 'paginas/emisora_pagina.dart';
import 'paginas/grupos_pagina.dart';
import 'paginas/jugar_pagina.dart';
import 'paginas/mensajes_pagina.dart';
import 'paginas/notificaciones_pagina.dart';
import 'paginas/perfil_pagina.dart';
import 'paginas/seguidores_ui.dart';
import 'paginas/subir_musica_comunidad.dart';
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
      return const AmigosPagina(seccion: SeccionAmigos.solicitudes);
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
    case 'etiqueta':
      // te etiquetaron en una historia o una nota: el perfil de quien lo hizo
      final u = d.datos['usuario'];
      return u == null || u.isEmpty ? const PerfilPagina() : PerfilPagina(usuario: u);
    case 'seguidor':
      // «Ana empezó a seguirte»: su perfil
      final u = d.datos['usuario'];
      return u == null || u.isEmpty ? const PerfilPagina() : PerfilPagina(usuario: u);
    case 'seguidores':
      // «Ana y 3 más empezaron a seguirte»: tu lista de seguidores
      final yo = s.cuenta.usuario;
      return yo.isEmpty
          ? const PerfilPagina()
          : SeguidoresPagina(usuario: yo, nombre: s.cuenta.nombre.isEmpty ? yo : s.cuenta.nombre, propio: true);
    case 'jugar':
      return switch (d.datos['juego']) {
        'adivina' => const AdivinaPagina(),
        'duelos' => const DuelosPagina(),
        _ => const JugarPagina(),
      };
    case 'momento':
      return const MomentoPagina();
    case 'emisora':
      // «Beto está en vivo»: la emisora; sin id (aviso viejo), su perfil
      final id = d.datos['id'];
      if (id != null && id.isNotEmpty) return EmisoraPagina(id: id);
      final u = d.datos['usuario'];
      return u == null || u.isEmpty ? null : PerfilPagina(usuario: u);
    case 'musica':
      // «Beto subió “Luna”» (id + usuario), «Beto subió 3 canciones» (usuario) o el resumen del día (nada):
      // la música de la comunidad, con lo recomendado arriba
      final id = d.datos['id'];
      final u = d.datos['usuario'];
      return ComunidadPagina(
          destacar: id == null || id.isEmpty ? null : id, de: u == null || u.isEmpty ? null : u);
    case 'ajustes':
      return const NotificacionesPagina();
  }
  return null;
}

Future<void> abrirDestinoAviso(NavigatorState nav, Servicios s, DestinoAviso d) async {
  final p = await paginaDeAviso(s, d);
  if (p != null && nav.mounted) unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => p)));
}

/// Con la app a la vista: el aviso que baja desde arriba, como en WhatsApp (aviso_arriba.dart). [capa] da la
/// capa de encima de todo; si no la hay, cae al aviso de abajo con «Ver».
bool mostrarAvisosEnApp(Servicios s, List<AvisoApp> avisos, {OverlayState? Function()? capa}) {
  if (avisos.isEmpty) return false;
  final c = capa?.call();
  if (c != null && c.mounted) return AvisoArriba.mostrar(c, s, avisos);
  if (s.mensajero.currentState == null) return false;
  final a = avisos.last;
  final extra = avisos.length > 1 ? ' (+${avisos.length - 1})' : '';
  s.avisar('${a.linea}$extra', etiqueta: 'Ver', deshacer: () => s.abrirEnlace?.call(a.enlace));
  return true;
}
