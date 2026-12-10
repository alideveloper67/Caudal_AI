// «Si mi foto es un GIF, en el Inicio (donde subo mis notas e historias) sale mi inicial y no el GIF».
// Nadie le pasaba mi foto a la fila de notas: sin nota ni historia propias, mi burbuja se quedaba con
// la inicial. Ahora usa la foto guardada en el teléfono (MiFoto), sea JPG o GIF.
import 'package:caudal/nucleo/mi_foto.dart';
import 'package:caudal/ui/paginas/notas_fila.dart';
import 'package:caudal/ui/paginas/perfil_comun.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(Widget hijo) => MaterialApp(
      theme: temaCaudal(),
      home: MediaQuery(
        data: const MediaQueryData(size: Size(412, 915), disableAnimations: true),
        child: Scaffold(body: SingleChildScrollView(child: hijo)),
      ),
    );

String _fotoDeMiBurbuja(WidgetTester t) => t.widget<AvatarPerfil>(find.byType(AvatarPerfil).first).fotoUrl;

void main() {
  tearDown(() => MiFoto.valor.value = ('', 0));

  testWidgets('mi burbuja de «Tu nota» lleva mi foto GIF, no la inicial', (t) async {
    MiFoto.valor.value = ('yo/avatar.gif', 7);
    await t.pumpWidget(_app(const FilaNotas(notas: [], mostrarVacia: true, miNombre: 'ali')));
    await t.pump();
    expect(_fotoDeMiBurbuja(t), 'yo/avatar.gif');
  });

  testWidgets('con foto normal también', (t) async {
    MiFoto.valor.value = ('yo/avatar.jpg', 7);
    await t.pumpWidget(_app(const FilaNotas(notas: [], mostrarVacia: true, miNombre: 'ali')));
    await t.pump();
    expect(_fotoDeMiBurbuja(t), 'yo/avatar.jpg');
  });

  testWidgets('sin foto, la inicial (como antes)', (t) async {
    await t.pumpWidget(_app(const FilaNotas(notas: [], mostrarVacia: true, miNombre: 'ali')));
    await t.pump();
    expect(_fotoDeMiBurbuja(t), '');
  });
}
