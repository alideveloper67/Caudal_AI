import 'package:flutter/material.dart';

import '../tema.dart';

// La foto del perfil en «Editar perfil»: dónde va, cómo se toca y qué se puede hacer con ella.
//
// Antes la foto colgaba 50 px por DEBAJO del Stack del fondo (Positioned con bottom negativo). Flutter
// dibuja lo que se sale de un Stack (Clip.none) pero NO le entrega los toques: la mitad de abajo de la foto
// y la camarita no respondían, y solo funcionaba la parte de arriba (donde va el gorrito). Ahora esos px
// son parte del Stack y la foto entera (camarita incluida) recibe el toque.

/// El fondo del perfil con la foto solapada en su borde de abajo, TODA dentro de los límites del Stack.
class CabeceraFotoEditable extends StatelessWidget {
  const CabeceraFotoEditable({super.key, required this.fondo, required this.foto, this.botonesFondo});

  /// Cuánto baja la foto por debajo del fondo.
  static const baja = 56.0;

  final Widget fondo;
  final Widget foto;

  /// Los botones de la imagen de fondo (arriba a la derecha).
  final Widget? botonesFondo;

  @override
  Widget build(BuildContext context) => Stack(alignment: Alignment.bottomCenter, children: [
        Padding(padding: const EdgeInsets.only(bottom: baja), child: fondo),
        if (botonesFondo != null) Positioned(right: 10, top: 10, child: botonesFondo!),
        Positioned(bottom: 0, child: foto),
      ]);
}

/// La foto con su camarita: un solo toque en cualquier parte (foto, camarita o adorno) abre el cambio
/// de foto. La camarita mide 48 dp y queda dentro de la foto, para que el dedo no falle.
class FotoPerfilEditable extends StatelessWidget {
  const FotoPerfilEditable({super.key, required this.foto, required this.alPulsar, this.ocupado = false});

  final Widget foto;
  final VoidCallback alPulsar;

  /// Mientras se prepara la foto elegida: la camarita gira y no se abre otra vez.
  final bool ocupado;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'Cambiar foto de perfil',
        child: GestureDetector(
          // opaco: también cuentan las esquinas transparentes alrededor de la foto redonda
          behavior: HitTestBehavior.opaque,
          onTap: ocupado ? null : alPulsar,
          child: Stack(children: [
            // los adornos (gorrito, marco...) nunca se quedan con el toque
            ExcludeSemantics(child: foto),
            Positioned(
              right: 0,
              bottom: 0,
              child: SizedBox(
                key: const ValueKey('camara_foto_perfil'),
                width: 48,
                height: 48,
                child: Center(
                  child: Container(
                    width: 40,
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: C.acento, shape: BoxShape.circle, border: Border.all(color: C.fondo, width: 3)),
                    child: ocupado
                        ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: C.acentoTexto))
                        : Icon(Icons.photo_camera_rounded, size: 18, color: C.acentoTexto),
                  ),
                ),
              ),
            ),
          ]),
        ),
      );
}

enum AccionFotoPerfil { galeria, gif, quitar }

/// Qué hacer con la foto. Si lo único posible es elegir de la galería, va directo (sin hoja).
Future<AccionFotoPerfil?> preguntarFotoPerfil(BuildContext context, {required bool hayFoto, required bool puedeGif}) {
  if (!hayFoto && !puedeGif) return Future.value(AccionFotoPerfil.galeria);
  return showModalBottomSheet<AccionFotoPerfil>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    backgroundColor: C.superficie,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Text('Foto de perfil', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_rounded),
            title: const Text('Elegir de la galería'),
            onTap: () => Navigator.of(context).pop(AccionFotoPerfil.galeria),
          ),
          if (puedeGif)
            ListTile(
              leading: const Icon(Icons.gif_box_rounded),
              title: const Text('Buscar un GIF'),
              onTap: () => Navigator.of(context).pop(AccionFotoPerfil.gif),
            ),
          if (hayFoto)
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded, color: Color(0xFFFF5A5F)),
              title: const Text('Quitar foto', style: TextStyle(color: Color(0xFFFF5A5F))),
              onTap: () => Navigator.of(context).pop(AccionFotoPerfil.quitar),
            ),
        ]),
      ),
    ),
  );
}
