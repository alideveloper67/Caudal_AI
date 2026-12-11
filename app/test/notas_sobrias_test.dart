// Los seis diseños de nota sobrios de donadores (supabase/disenos_donador_notas.sql) y el retoque de los
// recargados: claves, parientes de respaldo (iguales que nota_diseno_respaldo), contraste y que se dibujan.
import 'package:caudal/nucleo/disenos.dart';
import 'package:caudal/nucleo/perfil_social.dart';
import 'package:caudal/ui/paginas/notas_disenos.dart';
import 'package:caudal/ui/paginas/perfil_social_ui.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _nuevas = ['duotono', 'papel', 'atardecer', 'marmol', 'seda', 'tinta'];

double _contraste(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final (claro, oscuro) = la > lb ? (la, lb) : (lb, la);
  return (claro + 0.05) / (oscuro + 0.05);
}

NotaMusical _nota(String estilo) => NotaMusical.desde({
      'id': 9,
      'cancion': {'video_id': 'v1', 'titulo': 'Canción', 'artista': 'A', 'miniatura': ''},
      'texto': 'Esta me tiene en bucle',
      'estilo': estilo,
      'vence': DateTime.now().add(const Duration(hours: 3)).toUtc().toIso8601String(),
    })!;

void main() {
  test('claves y parientes como el servidor', () {
    expect(DisenosNota.clavesExclusivas.skip(4), _nuevas);
    expect(DisenosNota.claves.length, 10, reason: 'las de siempre no cambian');
    const servidor = {
      'aurora_boreal': 'noche', 'cosmos': 'noche', 'tinta': 'noche', 'oro': 'vinilo', 'seda': 'vinilo',
      'prisma': 'holograma', 'duotono': 'degradado', 'atardecer': 'degradado', 'papel': 'minimal', 'marmol': 'minimal',
    };
    for (final e in DisenosNota.clavesExclusivas) {
      expect(DisenosNota.respaldo(e), servidor[e], reason: e);
      expect(DisenosNota.valido(e.toUpperCase()), e);
    }
    expect(DisenosNota.nombre('marmol'), 'Mármol');
    expect(_nota('seda').estilo, 'seda');
  });

  test('el texto se lee sobre su fondo (4.5:1 o más)', () {
    // los exclusivos y los que se suavizaron (los degradados vivos de siempre no cambian)
    for (final e in [...DisenosNota.clavesExclusivas, 'neon', 'holograma']) {
      final a = AspectoNota.de(e);
      if (a.fondo.any((c) => c.a < 1)) continue; // el cristal es translúcido: depende de lo que hay detrás
      for (final f in a.fondo) {
        expect(_contraste(a.texto, f), greaterThanOrEqualTo(4.5), reason: '$e sobre $f');
      }
    }
    // el duotono sale del color del perfil: hasta con uno claro (amarillo, menta) el blanco se lee
    for (final tono in const [Color(0xFFFFE14D), Color(0xFF9DFFCB), Color(0xFFB0B0B0), Color(0xFF1A1A1A)]) {
      final a = AspectoNota.de('duotono', tono: tono);
      for (final f in a.fondo) {
        expect(_contraste(a.texto, f), greaterThanOrEqualTo(4.5), reason: 'duotono con $tono');
      }
    }
  });

  test('los sobrios no brillan ni giran', () {
    for (final e in _nuevas) {
      final a = AspectoNota.de(e);
      expect(a.brillo, isNull, reason: e);
      expect(a.girarFondo, isFalse, reason: e);
      expect(a.latir, isFalse, reason: e);
    }
  });

  for (final ancho in const [92.0, 150.0, 230.0]) {
    testWidgets('las seis se dibujan a $ancho de ancho, en burbuja y en grande', (t) async {
      for (final e in _nuevas) {
        await t.pumpWidget(MaterialApp(
          theme: temaCaudal(),
          home: Scaffold(
            body: Column(children: [
              BurbujaNota(nota: _nota(e), ancho: ancho, color: const Color(0xFFFFE14D)),
              SizedBox(
                width: 360,
                child: EscenarioNota(estilo: e, t: 3.1, alto: 260, child: BurbujaNotaDisenada(nota: _nota(e), ancho: ancho, t: 3.1, giro: 0.2)),
              ),
            ]),
          ),
        ));
        await t.pump(const Duration(milliseconds: 700));
        expect(t.takeException(), isNull, reason: '$e a $ancho');
      }
      await t.pumpWidget(const SizedBox());
    });
  }
}
