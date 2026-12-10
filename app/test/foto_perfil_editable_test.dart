// «No deja poner foto de perfil: solo funciona cuando le doy al gorrito». La foto de «Editar perfil»
// colgaba por debajo del Stack del fondo y Flutter no entrega toques fuera de los límites de un Stack:
// la camarita y la mitad de abajo de la foto estaban muertas. Estas pruebas tocan la foto en todas sus
// partes (camarita, centro, abajo, gorrito) y comprueban que se abre el cambio de foto.
import 'package:caudal/ui/cumpleanos.dart';
import 'package:caudal/ui/paginas/foto_perfil_editable.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _fondo = SizedBox(height: 150, width: double.infinity, child: ColoredBox(color: Colors.indigo));

/// Una foto de 112 px (104 + 4 de borde por lado) con gorrito de cumpleaños, como en la página.
Widget _fotoConGorro() => Container(
      padding: const EdgeInsets.all(4),
      child: const ConGorro(
        radio: 52,
        activo: true,
        child: SizedBox(width: 104, height: 104, child: DecoratedBox(decoration: BoxDecoration(color: Colors.teal, shape: BoxShape.circle))),
      ),
    );

Widget _app(Widget hijo) => MaterialApp(home: Scaffold(body: ListView(padding: const EdgeInsets.all(20), children: [hijo])));

void main() {
  testWidgets('la camarita, el centro, la parte de abajo y el gorrito abren el cambio de foto', (tester) async {
    var toques = 0;
    await tester.pumpWidget(_app(CabeceraFotoEditable(
      fondo: _fondo,
      foto: FotoPerfilEditable(key: const ValueKey('foto'), foto: _fotoConGorro(), alPulsar: () => toques++),
    )));
    final caja = tester.getRect(find.byKey(const ValueKey('foto')));
    expect(caja.width, greaterThanOrEqualTo(112));

    // la camarita: área táctil de al menos 48 dp
    final camara = find.byKey(const ValueKey('camara_foto_perfil'));
    expect(tester.getSize(camara).width, greaterThanOrEqualTo(48));
    expect(tester.getSize(camara).height, greaterThanOrEqualTo(48));
    await tester.tap(camara);
    expect(toques, 1, reason: 'la camarita debe abrir el cambio de foto');

    await tester.tapAt(caja.center);
    expect(toques, 2, reason: 'el centro de la foto');

    await tester.tapAt(Offset(caja.center.dx, caja.bottom - 8));
    expect(toques, 3, reason: 'la parte de abajo de la foto (antes caía fuera del Stack)');

    await tester.tapAt(Offset(caja.center.dx + 10, caja.top + 10));
    expect(toques, 4, reason: 'donde va el gorrito: no se queda con el toque');
  });

  testWidgets('así era antes: con la foto colgando fuera del Stack, la camarita no recibía el toque', (tester) async {
    var toques = 0;
    await tester.pumpWidget(_app(Stack(clipBehavior: Clip.none, alignment: Alignment.bottomCenter, children: [
      _fondo,
      Positioned(
        bottom: -50,
        child: FotoPerfilEditable(foto: _fotoConGorro(), alPulsar: () => toques++),
      ),
    ])));
    await tester.tap(find.byKey(const ValueKey('camara_foto_perfil')), warnIfMissed: false);
    expect(toques, 0);
  });

  testWidgets('sin foto y sin GIF va directo a la galería, sin hoja de por medio', (tester) async {
    AccionFotoPerfil? elegida;
    await tester.pumpWidget(_app(Builder(
      builder: (context) => FotoPerfilEditable(
        foto: _fotoConGorro(),
        alPulsar: () async => elegida = await preguntarFotoPerfil(context, hayFoto: false, puedeGif: false),
      ),
    )));
    await tester.tap(find.byKey(const ValueKey('camara_foto_perfil')));
    await tester.pumpAndSettle();
    expect(elegida, AccionFotoPerfil.galeria);
    expect(find.text('Foto de perfil'), findsNothing);
  });

  testWidgets('con foto: hoja corta con galería y quitar; galería elige foto', (tester) async {
    AccionFotoPerfil? elegida;
    var abiertas = 0;
    await tester.pumpWidget(_app(Builder(
      builder: (context) => FotoPerfilEditable(
        foto: _fotoConGorro(),
        alPulsar: () async {
          abiertas++;
          elegida = await preguntarFotoPerfil(context, hayFoto: true, puedeGif: false);
        },
      ),
    )));
    await tester.tap(find.byKey(const ValueKey('camara_foto_perfil')));
    await tester.pumpAndSettle();
    expect(find.text('Elegir de la galería'), findsOneWidget);
    expect(find.text('Quitar foto'), findsOneWidget);
    expect(find.text('Buscar un GIF'), findsNothing);
    expect(tester.getSize(find.widgetWithText(ListTile, 'Elegir de la galería')).height, greaterThanOrEqualTo(48));
    await tester.tap(find.text('Elegir de la galería'));
    await tester.pumpAndSettle();
    expect(elegida, AccionFotoPerfil.galeria);

    await tester.tap(find.byKey(const ValueKey('camara_foto_perfil')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Quitar foto'));
    await tester.pumpAndSettle();
    expect(elegida, AccionFotoPerfil.quitar);
    expect(abiertas, 2);
  });

  testWidgets('mientras se prepara la foto no se abre otra vez', (tester) async {
    var toques = 0;
    await tester.pumpWidget(_app(FotoPerfilEditable(foto: _fotoConGorro(), ocupado: true, alPulsar: () => toques++)));
    await tester.tap(find.byKey(const ValueKey('camara_foto_perfil')));
    await tester.pump();
    expect(toques, 0);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });
}
