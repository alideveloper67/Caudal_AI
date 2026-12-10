import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../premium/canje_pase.dart';
import '../premium/estilo_premium.dart';
import '../servicios.dart';
import '../tema.dart';

/// Donar a Caudal con Yape. Se abre desde Ajustes y desde las funciones exclusivas
/// de donadores (fondo, mascotita, GIF): un botón discreto que muestra el QR y
/// explica cómo mandar la captura del pago para que se compruebe.
///
/// El QR es la imagen `assets/donar/yape_qr.png`: para cambiarlo basta reemplazar ese archivo.
const numeroComprobante = '902464984';
const _qrAsset = 'assets/donar/yape_qr.png';

/// Abre el QR de Yape con las instrucciones.
Future<void> mostrarDonar(BuildContext context) => showDialog<void>(
      context: context,
      builder: (_) => const _DonarDialogo(),
    );

/// Aviso corto para las pantallas exclusivas: «Exclusivo para donadores · Donar aquí».
class AvisoDonar extends StatelessWidget {
  const AvisoDonar({super.key, this.texto = 'Exclusivo para donadores'});
  final String texto;

  @override
  Widget build(BuildContext context) => Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.center,
        spacing: 6,
        children: [
          Text(texto, style: estiloSecundario),
          TextButton.icon(
            onPressed: () => mostrarDonar(context),
            icon: Icon(Icons.favorite_border_rounded, size: 16, color: C.acento),
            label: const Text('Donar aquí'),
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
          ),
        ],
      );
}

class _DonarDialogo extends StatelessWidget {
  const _DonarDialogo();

  Future<void> _copiar(BuildContext context) async {
    await Clipboard.setData(const ClipboardData(text: numeroComprobante));
    if (context.mounted) Caudal.leer(context).avisar('Número copiado');
  }

  Future<void> _whatsapp(BuildContext context) async {
    final ok = await launchUrl(Uri.parse('https://wa.me/51$numeroComprobante'), mode: LaunchMode.externalApplication)
        .catchError((_) => false);
    if (!ok && context.mounted) Caudal.leer(context).avisar('No pude abrir WhatsApp. Escribe al $numeroComprobante.');
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: C.panel,
      insetPadding: const EdgeInsets.all(20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: C.borde)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 14),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const IconoPremium(Icons.favorite_border_rounded),
            const SizedBox(height: 12),
            const Text('Apoya a Caudal con Yape',
                textAlign: TextAlign.center, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: -0.3)),
            const SizedBox(height: 6),
            const Text(
              'Caudal es gratis. Si lo apoyas, tu cuenta pasa a ser «Donador de Caudal»:',
              textAlign: TextAlign.center,
              style: estiloSecundario,
            ),
            const SizedBox(height: 12),
            const _Beneficios(),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
              child: Image.asset(_qrAsset,
                  width: 260,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => const SizedBox(
                      width: 260,
                      height: 230,
                      child: Center(
                          child: Text('El QR de Yape aún no está disponible.',
                              textAlign: TextAlign.center, style: TextStyle(color: Colors.black54))))),
            ),
            const SizedBox(height: 16),
            const Text('Escanea el QR o yapea al $numeroComprobante',
                textAlign: TextAlign.center, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            const Text(
              'Después envía la captura del pago por WhatsApp a ese mismo número, con tu usuario de Caudal. '
              'La comprobamos y activamos tus beneficios.',
              textAlign: TextAlign.center,
              style: estiloSecundario,
            ),
            const SizedBox(height: 12),
            Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 4, children: [
              FilledButton.icon(
                onPressed: () => _whatsapp(context),
                icon: const Icon(Icons.chat_rounded, size: 18),
                label: const Text('Enviar captura'),
              ),
              OutlinedButton.icon(
                onPressed: () => _copiar(context),
                icon: const Icon(Icons.copy_rounded, size: 18),
                label: const Text(numeroComprobante),
              ),
            ]),
            const SizedBox(height: 6),
            TextButton.icon(
              onPressed: () {
                final nav = Navigator.of(context);
                final ctx = nav.context;
                nav.pop();
                mostrarCanjePase(ctx);
              },
              icon: const Icon(Icons.confirmation_number_outlined, size: 18),
              label: const Text('Tengo un código de prueba'),
            ),
            TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cerrar')),
          ]),
        ),
      ),
    );
  }
}

/// Lo que se desbloquea, en filas cortas: ícono lineal, título y qué hace.
class _Beneficios extends StatelessWidget {
  const _Beneficios();

  static const _lista = [
    (Icons.wallpaper_outlined, 'Fondo propio', 'Una imagen tuya detrás de toda la app.'),
    (Icons.gif_box_outlined, 'GIF en tu perfil', 'Una imagen animada en tu perfil.'),
    (Icons.pets_outlined, 'Mascotita', 'Camina por la barra de la canción.'),
    (Icons.tune_rounded, 'Personalizar', 'Marcos, efectos del nombre y temas de color.'),
  ];

  @override
  Widget build(BuildContext context) => TarjetaPremium(
        padding: const EdgeInsets.symmetric(horizontal: Esp.m, vertical: Esp.s),
        child: Column(children: [
          for (final (icono, titulo, texto) in _lista)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(children: [
                Icon(icono, size: 20, color: C.acento),
                const SizedBox(width: Esp.m),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(titulo, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                    Text(texto, style: estiloSubTarjeta),
                  ]),
                ),
              ]),
            ),
        ]),
      );
}
