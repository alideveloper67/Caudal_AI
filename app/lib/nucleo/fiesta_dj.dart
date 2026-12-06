/// «Orden de DJ» de la Fiesta: en qué orden poner lo que piden los invitados para que se pueda
/// mezclar bien, sin olvidar lo que la gente votó.
///
/// Igual que `escritorio/descargador/fiesta_dj.py` (mismas constantes, mismas cuentas y mismos
/// desempates: el teléfono y la PC dan el mismo orden).
///
/// Se elige la siguiente de una en una, desde lo que suena ahora (voraz, como hace un DJ en vivo):
///   costo(c) = paso(anterior → c) − empujón de los votos − premio por esperar
/// * paso: el costo de unión de los Platos y el mezclador (`costoUnion`: tempo, tonalidad Camelot y
///   salto de energía) más 1 si la energía baja de golpe (más de 0,1: en una fiesta no se desinfla).
///   Sin nada antes, se prefiere empezar tranquilo: 3 + 3 × energía. Si de alguna de las dos no se
///   sabe el ritmo, cuesta 6 (lo que cuesta una unión regular).
/// * votos: 1,5 por voto, hasta 6 (cuatro votos pesan como una unión regular).
/// * espera: 0,25 por cada canción pedida después, hasta 2 (nada se queda esperando para siempre).
/// A igualdad, la que se pidió antes.
library;

import 'mezcla_dj.dart' show costoUnion;
import 'ritmo.dart';

const double pesoVotoFiesta = 1.5;
const double topeVotosFiesta = 6.0;
const double costoSinRitmoFiesta = 6.0;
const double castigoBajadaFiesta = 1.0;
const double premioEsperaFiesta = 0.25;
const double topeEsperaFiesta = 2.0;

/// Lo que se sabe del ritmo de una canción de la fiesta (tempo, energía, tonalidad).
AnalisisRitmo? ritmoFiesta({double? bpm, double? energia, String? camelot, double? tonoConf}) {
  if (bpm == null || bpm < 40 || bpm > 240) return null;
  return AnalisisRitmo(
    bpm: bpm,
    energia: (energia ?? 0.5).clamp(0.0, 1.0),
    camelot: camelot ?? '',
    tonoConf: (tonoConf ?? 0).clamp(0.0, 1.0),
    confianza: 1,
  );
}

/// Lo que cuesta poner [c] después de [anterior].
double costoPasoFiesta(AnalisisRitmo? anterior, AnalisisRitmo? c) {
  final ok = c != null && c.valido;
  if (anterior == null || !anterior.valido) return ok ? 3.0 + 3.0 * c.energia.clamp(0.0, 1.0) : costoSinRitmoFiesta;
  if (!ok) return costoSinRitmoFiesta;
  var x = costoUnion(anterior, c);
  if (c.energia < anterior.energia - 0.1) x += castigoBajadaFiesta;
  return x;
}

/// Una canción que espera, para ordenarla: su [id] (orden de llegada), sus [votos] y su ritmo.
class CandidataFiesta {
  const CandidataFiesta(this.id, this.votos, this.ritmo);
  final int id;
  final int votos;
  final AnalisisRitmo? ritmo;
}

/// Los ids en el orden en que deben sonar, empezando después de [actual] (lo que suena).
List<int> ordenFiestaDj(List<CandidataFiesta> cola, {AnalisisRitmo? actual}) {
  final restantes = [...cola]..sort((a, b) => a.id.compareTo(b.id));
  // premio por esperar: cuántas se pidieron después de cada una
  final espera = <int, double>{
    for (var i = 0; i < restantes.length; i++)
      restantes[i].id: (premioEsperaFiesta * (restantes.length - 1 - i)).clamp(0.0, topeEsperaFiesta),
  };
  final salida = <int>[];
  var anterior = actual != null && actual.valido ? actual : null;
  while (restantes.isNotEmpty) {
    var mejor = 0;
    var costoMejor = double.infinity;
    for (var i = 0; i < restantes.length; i++) {
      final c = restantes[i];
      final costo = costoPasoFiesta(anterior, c.ritmo) -
          (pesoVotoFiesta * c.votos).clamp(0.0, topeVotosFiesta) -
          espera[c.id]!;
      if (costo < costoMejor - 1e-9) {
        costoMejor = costo;
        mejor = i;
      }
    }
    final elegida = restantes.removeAt(mejor);
    salida.add(elegida.id);
    if (elegida.ritmo != null && elegida.ritmo!.valido) anterior = elegida.ritmo;
  }
  return salida;
}

/// «124 BPM · 8A · energía alta» para enseñar junto a una canción ('' si no se sabe nada).
String textoRitmoFiesta(AnalisisRitmo? r) {
  if (r == null || !r.valido) return '';
  final e = r.energia;
  final energia = e >= 0.66 ? 'energía alta' : (e >= 0.33 ? 'energía media' : 'energía baja');
  return [
    '${r.bpm.round()} BPM',
    if (r.camelotFiable.isNotEmpty) r.camelotFiable,
    energia,
  ].join(' · ');
}
