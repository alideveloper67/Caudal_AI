import 'package:caudal/nucleo/fiesta.dart';
import 'package:caudal/nucleo/fiesta_dj.dart';
import 'package:caudal/nucleo/fiesta_invitado.dart';
import 'package:caudal/nucleo/ritmo.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// Una base de fiesta en memoria con las mismas reglas que supabase/fiesta.sql y fiesta_dj.sql (cola
/// por votos o por el orden de DJ, aprobar pedidos, límite por invitado, quitar, tomar, sonando y
/// cerrar). Las reglas de verdad se prueban en supabase/pruebas/fiesta*.prueba.mjs; aquí se prueba lo
/// que hace la app con ellas. Con [sinDj] imita un servidor que aún no tiene fiesta_dj.sql.
class BaseFalsa {
  BaseFalsa({this.sinDj = false});
  final bool sinDj;
  final llamadas = <String>[];
  final cola = <Map<String, dynamic>>[];
  final pendientes = <Map<String, dynamic>>[];
  final rechazadas = <Map<String, dynamic>>[];
  final sonadas = <Map<String, dynamic>>[];
  Map<String, dynamic>? sonando;
  bool abierta = true;
  bool aprobar = false;
  bool ordenDj = false;
  int caduca = 1800000000000;
  int limite = 5;
  int version = 1;
  int _id = 0;
  List<int>? ultimoOrden;

  static const _dj = {
    'fiesta_ver_anfitrion', 'fiesta_ajustes', 'fiesta_decidir', 'fiesta_aprobar_todos', 'fiesta_orden', 'fiesta_alargar',
  };

  Map<String, dynamic> pedir(String vid, {String nombre = 'Ana', int votos = 0, double? bpm, double? energia,
      String? camelot, double? tonoConf}) {
    final c = {'id': ++_id, 'video_id': vid, 'titulo': 'Canción $vid', 'artista': 'Artista', 'duracion': 200,
        'nombre': nombre, 'votos': votos, 'estado': aprobar ? 'pendiente' : 'cola',
        'miniatura': 'https://i.ytimg.com/vi/$vid/hqdefault.jpg', 'bpm': bpm, 'energia': energia,
        'camelot': camelot, 'tono_conf': tonoConf};
    (aprobar ? pendientes : cola).add(c);
    version++;
    return c;
  }

  Map<String, dynamic> ver({bool anfitrion = false}) => {
        'codigo': 'ABC234', 'nombre': 'Cumple', 'abierta': abierta, 'limite': limite, 'version': version,
        'invitados': 2, 'sonando': sonando, 'cola': ordenada(), 'sonadas': sonadas,
        if (!sinDj) ...{
          'aprobar': aprobar, 'orden_dj': ordenDj, 'caduca': caduca, 'ahora': caduca - 6 * 3600000,
          'caducada': false, 'esperando': pendientes.length,
          'pendientes': anfitrion ? pendientes : null,
        },
      };

  List<Map<String, dynamic>> ordenada() => [...cola]
    ..sort((a, b) {
      if (ordenDj) {
        final pa = (a['puesto'] as int?) ?? 1000000, pb = (b['puesto'] as int?) ?? 1000000;
        if (pa != pb) return pa - pb;
      }
      return (b['votos'] as int) != (a['votos'] as int)
          ? (b['votos'] as int) - (a['votos'] as int)
          : (a['id'] as int) - (b['id'] as int);
    });

  Future<dynamic> llamar(String nombre, Map<String, dynamic> p) async {
    llamadas.add(nombre);
    if (sinDj && _dj.contains(nombre)) {
      throw const ErrorFiesta('La fiesta todavía no está activa en el servidor de Caudal.');
    }
    if (nombre != 'fiesta_crear' && nombre != 'fiesta_ver' && p['p_clave'] != 'secreta') {
      throw const ErrorFiesta('Solo el anfitrión puede hacer eso en esta fiesta.');
    }
    switch (nombre) {
      case 'fiesta_crear':
        limite = p['p_limite'] as int;
        return {'codigo': 'ABC234', 'clave': 'secreta'};
      case 'fiesta_ver':
        return ver();
      case 'fiesta_ver_anfitrion':
        return ver(anfitrion: true);
      case 'fiesta_quitar':
        cola.removeWhere((c) => c['id'] == p['p_cancion']);
      case 'fiesta_limite':
        limite = p['p_limite'] as int;
      case 'fiesta_cerrar':
        abierta = false;
        sonando = null;
      case 'fiesta_tomar':
        if (!abierta || cola.isEmpty) return null;
        final c = ordenada().first;
        cola.remove(c);
        version++;
        return {...c, 'estado': 'sonando'};
      case 'fiesta_sonando':
        sonando = p['p_pista'] as Map<String, dynamic>?;
      case 'fiesta_ajustes':
        if (p['p_aprobar'] is bool) {
          aprobar = p['p_aprobar'] as bool;
          if (!aprobar) {
            cola.addAll([for (final c in pendientes) {...c, 'estado': 'cola'}]);
            pendientes.clear();
          }
        }
        if (p['p_orden_dj'] is bool) {
          ordenDj = p['p_orden_dj'] as bool;
          if (!ordenDj) {
            for (final c in cola) {
              c['puesto'] = null;
            }
          }
        }
      case 'fiesta_decidir':
        final i = pendientes.indexWhere((c) => c['id'] == p['p_cancion']);
        if (i < 0) throw const ErrorFiesta('Ese pedido ya no espera tu respuesta.');
        final c = pendientes.removeAt(i);
        if (p['p_aprobar'] == true) {
          cola.add({...c, 'estado': 'cola'});
        } else {
          rechazadas.add({...c, 'estado': 'rechazada', 'motivo': 'rechazada'});
        }
      case 'fiesta_aprobar_todos':
        cola.addAll([for (final c in pendientes) {...c, 'estado': 'cola'}]);
        pendientes.clear();
      case 'fiesta_orden':
        ultimoOrden = [...(p['p_ids'] as List).cast<int>()];
        for (final c in cola) {
          final i = ultimoOrden!.indexOf(c['id'] as int);
          c['puesto'] = i < 0 ? null : i + 1;
        }
        ordenDj = true;
      case 'fiesta_alargar':
        caduca += 12 * 3600000;
      default:
        throw StateError(nombre);
    }
    version++;
    return ver(anfitrion: nombre != 'fiesta_ver');
  }
}

class ReproductorFalso extends ChangeNotifier implements ControlFiesta {
  @override
  Json? actual;
  @override
  List<Json> proximas = [];
  @override
  bool parado = true;
  @override
  bool enPausa = false;
  @override
  int posicionMs = 0;
  @override
  int duracionMs = 0;
  final puestas = <String>[];

  void sonar(Json p, {int dur = 200000, int pos = 0}) {
    actual = p;
    parado = false;
    enPausa = false;
    duracionMs = dur;
    posicionMs = pos;
    notifyListeners();
  }

  @override
  void ponerDespues(Json pista) {
    proximas.insert(0, pista);
    puestas.add('despues:${pista['video_id']}');
    notifyListeners();
  }

  @override
  Future<void> ponerAhora(Json pista) async {
    puestas.add('ahora:${pista['video_id']}');
    sonar(pista);
  }

  /// Termina la canción y pasa a la siguiente de la cola.
  void avanzar() {
    if (proximas.isEmpty) {
      actual = null;
      parado = true;
      notifyListeners();
      return;
    }
    sonar(proximas.removeAt(0));
  }
}

Json pistaSuelta(String vid) => {'video_id': vid, 'titulo': 'Mía $vid', 'artista': 'Yo', 'duracion': 180};

void main() {
  group('modelos', () {
    test('lee fiesta_ver y ordena la cola como la base', () {
      final e = EstadoFiesta.desde({
        'codigo': 'ABC234', 'nombre': '', 'abierta': true, 'limite': 3, 'version': 4, 'invitados': 7,
        'cola': [
          {'id': 5, 'video_id': 'BBBBBBBBBBB', 'titulo': 'B', 'votos': 1},
          {'id': 3, 'video_id': 'CCCCCCCCCCC', 'titulo': 'C', 'votos': 1},
          {'id': 9, 'video_id': 'DDDDDDDDDDD', 'titulo': 'D', 'votos': 4},
          {'id': 10, 'video_id': 'malo', 'titulo': 'X'},
          'basura',
        ],
        'sonadas': [
          {'id': 1, 'video_id': 'AAAAAAAAAAA', 'estado': 'sonando'},
          {'id': 2, 'video_id': 'EEEEEEEEEEE', 'estado': 'sonada'},
        ],
        'sonando': {'video_id': 'AAAAAAAAAAA', 'titulo': 'Suena', 'miniatura': 'javascript:x', 'fiesta_id': 1, 'pausa': true},
      })!;
      expect(e.nombre, 'Fiesta');
      expect(e.cola.map((c) => c.id), [9, 3, 5]);
      expect(e.siguiente!.id, 9);
      expect(e.sonadas.map((c) => c.id), [2]);
      expect(e.sonando!.miniatura, '');
      expect(e.sonando!.pausa, isTrue);
      expect(e.sonando!.fiestaId, 1);
      expect(EstadoFiesta.desde(null), isNull);
    });

    test('la canción pedida se convierte en pista con fiesta_id', () {
      final c = CancionFiesta.desde({'id': 7, 'video_id': 'kJQP7kiw5Fk', 'titulo': 'Despacito', 'artista': 'Luis Fonsi',
          'duracion': 229, 'nombre': 'Beto'})!;
      final p = c.comoPista();
      expect(p['video_id'], 'kJQP7kiw5Fk');
      expect(p['artista'], 'Luis Fonsi');
      expect(p['duracion'], 229);
      expect(p['fiesta_id'], 7);
      expect(p['clave'], 'yt:kJQP7kiw5Fk');
      expect(c.quien, 'Beto');
    });

    test('enlace, código y textos', () {
      expect(enlaceFiesta('ABC234'), 'https://caudal-musica.netlify.app/fiesta/ABC234');
      expect(codigoVisible('ABC234'), 'ABC 234');
      expect(textoLimite(0), contains('todas'));
      expect(textoLimite(1), contains('1 canción'));
      expect(textoLimite(5), contains('5 canciones'));
    });

    test('mensajes de error', () {
      expect(mensajeErrorFiesta(400, '{"code":"P0001","message":"Esta fiesta ya terminó: el anfitrión la cerró."}'),
          startsWith('Esta fiesta ya terminó'));
      expect(mensajeErrorFiesta(404, '{"code":"PGRST202","message":"Could not find the function"}'), contains('todavía no está activa'));
      expect(mensajeErrorFiesta(0, ''), contains('internet'));
      expect(mensajeErrorFiesta(403, '{"code":"42501","message":"permission denied"}'), 'Algo falló. Vuelve a intentarlo.');
    });
  });

  group('cuándo poner la siguiente', () {
    test('casos', () {
      expect(debeTomarSiguiente(hayActual: false, parado: true, restanteMs: null, hayPendiente: false), isTrue);
      expect(debeTomarSiguiente(hayActual: true, parado: true, restanteMs: 100000, hayPendiente: false), isTrue);
      expect(debeTomarSiguiente(hayActual: true, parado: false, restanteMs: 100000, hayPendiente: false), isFalse);
      expect(debeTomarSiguiente(hayActual: true, parado: false, restanteMs: 25000, hayPendiente: false), isTrue);
      expect(debeTomarSiguiente(hayActual: true, parado: false, restanteMs: 3000, hayPendiente: true), isFalse);
      expect(debeTomarSiguiente(hayActual: false, parado: true, restanteMs: null, hayPendiente: true), isFalse);
      expect(debeTomarSiguiente(hayActual: true, parado: false, restanteMs: null, hayPendiente: false), isFalse);
      expect(hayDeFiestaEnCola([pistaSuelta('x'), {'fiesta_id': 3}]), isTrue);
      expect(hayDeFiestaEnCola([pistaSuelta('x')]), isFalse);
    });

    test('lo que se manda como «suena»', () {
      final p = pistaParaSonando({...pistaSuelta('AAAAAAAAAAA'), 'fiesta_id': 4, 'miniatura': 'file:///c'}, posMs: -5, pausa: true)!;
      expect(p['pos_ms'], 0);
      expect(p['pausa'], isTrue);
      expect(p['fiesta_id'], 4);
      expect(p['miniatura'], '');
      expect(pistaParaSonando(null), isNull);
    });
  });

  group('la fiesta del anfitrión', () {
    late BaseFalsa base;
    late ReproductorFalso rep;
    late FiestaAnfitrion f;

    setUp(() async {
      base = BaseFalsa();
      rep = ReproductorFalso();
      f = await FiestaAnfitrion.crear(control: rep, nombre: 'Cumple', limite: 3, llamar: base.llamar, conTiempoReal: false);
    });
    tearDown(() async {
      if (!f.cerrada) await f.cerrar();
    });

    test('crear guarda código, clave y límite', () {
      expect(f.codigo, 'ABC234');
      expect(f.clave, 'secreta');
      expect(base.limite, 3);
      expect(f.estado!.nombre, 'Cumple');
    });

    test('sin nada sonando, la primera pedida suena sola', () async {
      base.pedir('AAAAAAAAAAA');
      await f.refrescar();
      await f.revisarSiguiente();
      expect(rep.puestas, ['ahora:AAAAAAAAAAA']);
      expect(rep.actual!['fiesta_id'], isNotNull);
    });

    test('la más votada va detrás de lo que suena cuando faltan 25 s', () async {
      rep.sonar(pistaSuelta('MIAMIAMIA01'), dur: 200000, pos: 10000);
      base.pedir('AAAAAAAAAAA', votos: 0);
      base.pedir('BBBBBBBBBBB', votos: 3);
      await f.refrescar();
      await f.revisarSiguiente();
      expect(rep.puestas, isEmpty, reason: 'aún falta mucho');
      rep.posicionMs = 180000;
      await f.revisarSiguiente();
      expect(rep.puestas, ['despues:BBBBBBBBBBB']);
      await f.revisarSiguiente();
      expect(rep.puestas.length, 1, reason: 'ya hay una de la fiesta esperando');
      rep.avanzar(); // empieza la pedida
      rep.posicionMs = 190000;
      await f.revisarSiguiente();
      expect(rep.puestas.last, 'despues:AAAAAAAAAAA');
    });

    test('sin modo automático no pone nada; «poner la siguiente» a mano sí', () async {
      f.fijarAutomatico(false);
      base.pedir('AAAAAAAAAAA');
      await f.refrescar();
      await f.revisarSiguiente();
      expect(rep.puestas, isEmpty);
      expect(await f.tomarSiguiente(), isTrue);
      expect(rep.puestas, ['ahora:AAAAAAAAAAA']);
      expect(await f.tomarSiguiente(), isFalse, reason: 'cola vacía');
    });

    test('avisa de lo que suena al cambiar de pista y al pausar', () async {
      rep.sonar({...pistaSuelta('AAAAAAAAAAA'), 'fiesta_id': 1}, pos: 4000);
      await Future<void>.delayed(const Duration(milliseconds: 450));
      expect(base.sonando!['video_id'], 'AAAAAAAAAAA');
      expect(base.sonando!['fiesta_id'], 1);
      expect(base.sonando!['pausa'], isFalse);
      rep.enPausa = true;
      rep.notifyListeners();
      await Future<void>.delayed(const Duration(milliseconds: 950));
      expect(base.sonando!['pausa'], isTrue);
      final n = base.llamadas.where((l) => l == 'fiesta_sonando').length;
      rep.notifyListeners(); // sin cambios: no manda nada
      await Future<void>.delayed(const Duration(milliseconds: 950));
      expect(base.llamadas.where((l) => l == 'fiesta_sonando').length, n);
    });

    test('quitar, cambiar el límite y poner ahora', () async {
      base.pedir('AAAAAAAAAAA');
      base.pedir('BBBBBBBBBBB');
      await f.refrescar();
      await f.quitar(f.estado!.cola.first);
      expect(f.estado!.cola.map((c) => c.videoId), ['BBBBBBBBBBB']);
      await f.fijarLimite(0);
      expect(f.estado!.limite, 0);
      await f.fijarLimite(99);
      expect(base.limite, 50, reason: 'se recorta al máximo');
      rep.sonar(pistaSuelta('MIAMIAMIA01'));
      await f.ponerAhora(f.estado!.cola.first);
      expect(rep.puestas, ['ahora:BBBBBBBBBBB']);
    });

    test('un error de la base se enseña tal cual', () async {
      final mala = BaseFalsa();
      final g = await FiestaAnfitrion.crear(control: ReproductorFalso(), llamar: (n, p) {
        if (n == 'fiesta_quitar') throw const ErrorFiesta('Esa canción ya no está en la cola.');
        return mala.llamar(n, p);
      }, conTiempoReal: false);
      mala.pedir('AAAAAAAAAAA');
      await g.refrescar();
      await g.quitar(g.estado!.cola.first);
      expect(g.error, 'Esa canción ya no está en la cola.');
      await g.cerrar();
    });

    test('cerrar la cierra para todos y suelta el reproductor', () async {
      FiestaAnfitrion.activa.value = f;
      base.pedir('AAAAAAAAAAA');
      await f.cerrar();
      expect(base.abierta, isFalse);
      expect(f.cerrada, isTrue);
      expect(FiestaAnfitrion.activa.value, isNull);
      // ya no pone canciones ni avisa
      final n = base.llamadas.length;
      rep.sonar(pistaSuelta('MIAMIAMIA01'));
      await f.revisarSiguiente();
      expect(await f.tomarSiguiente(), isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(base.llamadas.length, n);
    });
  });

  group('aprobar pedidos y orden de DJ (fiesta_dj.sql)', () {
    test('lee los campos nuevos y ordena por puesto con orden de DJ', () {
      final e = EstadoFiesta.desde({
        'codigo': 'ABC234', 'abierta': true, 'version': 2, 'aprobar': true, 'orden_dj': true,
        'caduca': 1000 * 60 * 90, 'ahora': 0 + 1000 * 60 * 30, 'esperando': 1, 'mias': 2, 'rechazos': 1,
        'cola': [
          {'id': 1, 'video_id': 'AAAAAAAAAAA', 'votos': 5},
          {'id': 2, 'video_id': 'BBBBBBBBBBB', 'votos': 0, 'puesto': 1, 'bpm': 124, 'energia': 0.8, 'camelot': '8A', 'tono_conf': 0.9},
          {'id': 3, 'video_id': 'CCCCCCCCCCC', 'votos': 1, 'puesto': 2},
        ],
        'pendientes': [
          {'id': 4, 'video_id': 'DDDDDDDDDDD', 'estado': 'pendiente'},
          {'id': 5, 'video_id': 'EEEEEEEEEEE', 'estado': 'cola'},
        ],
        'mis_pedidos': [
          {'id': 6, 'video_id': 'FFFFFFFFFFF', 'estado': 'rechazada', 'motivo': 'caducada'},
        ],
      })!;
      expect(e.cola.map((c) => c.id), [2, 3, 1], reason: 'primero por puesto; sin puesto, detrás');
      expect(e.aprobar && e.ordenDj, isTrue);
      expect(e.minutosRestantes, 60);
      expect(e.pendientes!.map((c) => c.id), [4]);
      expect(e.cola.first.ritmo!.bpm, 124);
      expect(textoRitmoFiesta(e.cola.first.ritmo), '124 BPM · 8A · energía alta');
      expect(textoPedido(e.misPedidos.single), 'Nadie la aprobó a tiempo');
      expect(textoPedido(const CancionFiesta(id: 1, videoId: 'x', estado: 'pendiente')), contains('Esperando'));
      expect(textoPedido(const CancionFiesta(id: 1, videoId: 'x', estado: 'rechazada', motivo: 'rechazada')),
          'El anfitrión no la aprobó');
      // sin el SQL nuevo: no hay pendientes ni orden de DJ y se ordena por votos
      final viejo = EstadoFiesta.desde({'codigo': 'ABC234', 'cola': [
        {'id': 1, 'video_id': 'AAAAAAAAAAA', 'votos': 0, 'puesto': 1},
        {'id': 2, 'video_id': 'BBBBBBBBBBB', 'votos': 2},
      ]})!;
      expect(viejo.pendientes, isNull);
      expect(viejo.cola.map((c) => c.id), [2, 1]);
    });

    test('el anfitrión aprueba, rechaza y aprueba todos', () async {
      final base = BaseFalsa();
      final f = await FiestaAnfitrion.crear(control: ReproductorFalso(), llamar: base.llamar, conTiempoReal: false, aprobar: true);
      expect(base.aprobar, isTrue);
      expect(base.llamadas, contains('fiesta_ver_anfitrion'));
      final a = base.pedir('AAAAAAAAAAA');
      final b = base.pedir('BBBBBBBBBBB');
      base.pedir('CCCCCCCCCCC');
      base.pedir('DDDDDDDDDDD');
      await f.refrescar();
      expect(f.estado!.pendientes!.length, 4);
      expect(f.estado!.cola, isEmpty);
      await f.decidir(f.estado!.pendientes!.firstWhere((c) => c.id == a['id']), true);
      await f.decidir(f.estado!.pendientes!.firstWhere((c) => c.id == b['id']), false);
      expect(f.estado!.cola.map((c) => c.videoId), ['AAAAAAAAAAA']);
      expect(base.rechazadas.single['video_id'], 'BBBBBBBBBBB');
      await f.aprobarTodos();
      expect(f.estado!.pendientes, isEmpty);
      expect(f.estado!.cola.length, 3);
      // apagar «aprobar»: lo que espere entra solo
      base.pedir('EEEEEEEEEEE');
      await f.fijarAprobacion(false);
      expect(f.estado!.aprobar, isFalse);
      expect(f.estado!.cola.length, 4);
      await f.alargar();
      expect(base.caduca, 1800000000000 + 12 * 3600000);
      await f.cerrar();
    });

    test('con orden de DJ, la app manda el orden calculado con los ritmos de este aparato', () async {
      final base = BaseFalsa();
      final rep = ReproductorFalso();
      final medidos = {
        'yt:AAAAAAAAAAA': AnalisisRitmo(bpm: 128, energia: 0.8, camelot: '8A', tonoConf: 0.9),
        'yt:MIAMIAMIA01': AnalisisRitmo(bpm: 125, energia: 0.7, camelot: '8A', tonoConf: 0.9),
      };
      final f = await FiestaAnfitrion.crear(control: rep, llamar: base.llamar, conTiempoReal: false,
          cargarRitmos: () async => medidos);
      f.fijarAutomatico(false);
      base.pedir('AAAAAAAAAAA');
      base.pedir('BBBBBBBBBBB', votos: 1, bpm: 90, energia: 0.3, camelot: '3B', tonoConf: 0.8); // ritmo que mandó el invitado
      base.pedir('CCCCCCCCCCC', votos: 0, bpm: 126, energia: 0.7, camelot: '9A', tonoConf: 0.9);
      rep.sonar(pistaSuelta('MIAMIAMIA01'));
      await f.refrescar();
      await f.fijarOrdenDj(true);
      // el aviso de «suena» (400 ms) también reprograma el envío del orden (800 ms)
      await Future<void>.delayed(const Duration(milliseconds: 2000));
      final esperado = ordenFiestaDj([
        CandidataFiesta(1, 0, medidos['yt:AAAAAAAAAAA']),
        CandidataFiesta(2, 1, ritmoFiesta(bpm: 90, energia: 0.3, camelot: '3B', tonoConf: 0.8)),
        CandidataFiesta(3, 0, ritmoFiesta(bpm: 126, energia: 0.7, camelot: '9A', tonoConf: 0.9)),
      ], actual: medidos['yt:MIAMIAMIA01']);
      expect(base.ultimoOrden, esperado);
      expect(f.estado!.cola.map((c) => c.id), esperado);
      expect(esperado, [1, 3, 2], reason: 'la lenta y en otro tono, al final aunque tenga un voto');
      // ya ordenada: no se vuelve a mandar
      final n = base.llamadas.where((l) => l == 'fiesta_orden').length;
      await f.refrescar();
      await Future<void>.delayed(const Duration(milliseconds: 1000));
      expect(base.llamadas.where((l) => l == 'fiesta_orden').length, n);
      // tomar respeta el orden de DJ
      expect(await f.tomarSiguiente(), isTrue);
      const vids = {1: 'AAAAAAAAAAA', 2: 'BBBBBBBBBBB', 3: 'CCCCCCCCCCC'};
      expect(rep.puestas, ['despues:${vids[esperado.first]}']);
      await f.cerrar();
    });

    test('con un servidor sin fiesta_dj.sql sigue funcionando como antes', () async {
      final base = BaseFalsa(sinDj: true);
      final f = await FiestaAnfitrion.crear(control: ReproductorFalso(), llamar: base.llamar, conTiempoReal: false, aprobar: true);
      expect(f.sinFuncionesDj, isTrue);
      expect(f.estado, isNotNull);
      expect(f.error, contains('todavía no está activo'));
      base.pedir('AAAAAAAAAAA');
      await f.refrescar();
      expect(f.estado!.cola.single.videoId, 'AAAAAAAAAAA');
      await f.cerrar();
    });
  });

  group('invitado desde la app', () {
    test('código, token y lo que se manda al pedir', () {
      expect(normalizarCodigoFiesta('abc 234'), 'ABC234');
      expect(normalizarCodigoFiesta('https://caudal-musica.netlify.app/fiesta/ABC234?x=1'), 'ABC234');
      expect(normalizarCodigoFiesta('ABC-23O'), '', reason: 'la O no existe en los códigos');
      final t = nuevoTokenFiesta();
      expect(tokenFiestaValido(t), isTrue);
      expect(t.length, 32);
      expect(tokenFiestaValido('corto'), isFalse);
      final p = pistaParaPedir({'video_id': 'AAAAAAAAAAA', 'titulo': 'T', 'duracion': 200.4},
          AnalisisRitmo(bpm: 124.567, energia: 0.81234, camelot: '8A', tonoConf: 0.9));
      expect(p['bpm'], 124.57);
      expect(p['energia'], 0.812);
      expect(p['camelot'], '8A');
      expect(p['duracion'], 200);
      final sinTono = pistaParaPedir({'video_id': 'AAAAAAAAAAA'}, AnalisisRitmo(bpm: 124, camelot: '8A', tonoConf: 0.1));
      expect(sinTono.containsKey('camelot'), isFalse, reason: 'un tono poco fiable no se manda');
      expect(pistaParaPedir({'video_id': 'AAAAAAAAAAA'}, null).containsKey('bpm'), isFalse);
    });

    test('cuántas le quedan y si ya está pedida', () {
      final e = EstadoFiesta.desde({'codigo': 'ABC234', 'limite': 3, 'mias': 2,
        'cola': [{'id': 1, 'video_id': 'AAAAAAAAAAA'}],
        'mis_pedidos': [{'id': 2, 'video_id': 'BBBBBBBBBBB', 'estado': 'pendiente'}]})!;
      expect(quedanPorPedir(e), 1);
      expect(textoQuedan(e), 'Te queda 1 canción por pedir.');
      expect(yaPedida(e, 'AAAAAAAAAAA') && yaPedida(e, 'BBBBBBBBBBB'), isTrue);
      expect(yaPedida(e, 'CCCCCCCCCCC'), isFalse);
      expect(textoQuedan(EstadoFiesta.desde({'codigo': 'X', 'limite': 3, 'rechazos': 3})), contains('solo puedes votar'));
      expect(quedanPorPedir(EstadoFiesta.desde({'codigo': 'X', 'limite': 0})), isNull);
    });

    test('entra, pide con su ritmo, vota y ve sus pedidos', () async {
      final llamadas = <String, Map<String, dynamic>>{};
      var version = 1;
      Map<String, dynamic> estado({List<Map<String, dynamic>> cola = const [], List<Map<String, dynamic>> mios = const []}) =>
          {'codigo': 'ABC234', 'abierta': true, 'limite': 2, 'version': ++version, 'aprobar': true, 'cola': cola,
            'mis_pedidos': mios, 'mias': mios.length + cola.where((c) => c['mia'] == true).length};
      final g = FiestaInvitado(codigo: 'ABC234', token: 'x' * 32, nombre: 'Lu', conTiempoReal: false,
          ritmoDe: (p) => p['video_id'] == 'AAAAAAAAAAA' ? AnalisisRitmo(bpm: 120, energia: 0.6) : null,
          llamar: (n, p) async {
            llamadas[n] = p;
            return switch (n) {
              'fiesta_entrar' || 'fiesta_ver' => estado(),
              'fiesta_anadir' => estado(mios: [{'id': 7, 'video_id': 'AAAAAAAAAAA', 'estado': 'pendiente'}]),
              'fiesta_votar' => estado(cola: [{'id': 8, 'video_id': 'CCCCCCCCCCC', 'votos': 1, 'vote': true}]),
              _ => throw const ErrorFiesta('Esa canción ya está en la cola.'),
            };
          });
      await g.entrar();
      expect(llamadas['fiesta_entrar']!['p_nombre'], 'Lu');
      expect(g.estado!.aprobar, isTrue);
      expect(await g.pedir({'video_id': 'AAAAAAAAAAA', 'titulo': 'Uno'}), isTrue);
      expect((llamadas['fiesta_anadir']!['p_pista'] as Map)['bpm'], 120);
      expect(g.estado!.misPedidos.single.esperando, isTrue);
      expect(await g.pedir({'video_id': 'malo'}), isFalse);
      expect(g.error, contains('YouTube Music'));
      await g.votar(const CancionFiesta(id: 8, videoId: 'CCCCCCCCCCC'), true);
      expect(llamadas['fiesta_votar']!['p_voto'], isTrue);
      expect(g.estado!.cola.single.vote, isTrue);
      await g.salir();
    });
  });
}
