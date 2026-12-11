// «Letra en la pantalla de bloqueo» (beneficio de donador): qué se le manda a Android y cuándo. Solo cuando
// cambia algo (la canción, sonando o en pausa, el verso); nada sin beneficios; se apaga sola si se pierden.
import 'package:caudal/nucleo/letras_cache.dart';
import 'package:caudal/nucleo/pantalla_bloqueo_caudal.dart';
import 'package:caudal/nucleo/premium.dart';
import 'package:caudal/ui/premium/pantalla_bloqueo_ui.dart';
import 'package:caudal/ui/tema.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Puente extends PuentePantallaBloqueo {
  final llamadas = <(String, Object?)>[];
  Iterable<Object?> de(String m) => llamadas.where((x) => x.$1 == m).map((x) => x.$2);

  @override
  Future<void> configurar(bool activa) async => llamadas.add(('configurar', activa));
  @override
  Future<void> cancion(Map<String, Object?> datos) async => llamadas.add(('cancion', Map.of(datos)));
  @override
  Future<void> verso(Map<String, Object?> datos) async => llamadas.add(('verso', Map.of(datos)));
  @override
  Future<void> estado(bool sonando) async => llamadas.add(('estado', sonando));
  @override
  Future<void> quitar() async => llamadas.add(('quitar', null));
}

class _Rep extends ChangeNotifier {
  Map<String, dynamic>? actual;
  bool sonando = false;
  final posicion = ValueNotifier(Duration.zero);

  void poner(Map<String, dynamic>? p, {bool suena = true}) {
    actual = p;
    sonando = suena;
    notifyListeners();
  }
}

const cancion = {'clave': 'yt:1', 'titulo': 'Uno', 'artista': 'A', 'miniatura': 'https://i/1.jpg'};

void _premium(bool si) {
  Premium.i.estado = si ? const EstadoPremium(premium: true, tipo: 'donador') : EstadoPremium.ninguno;
  // ignore: invalid_use_of_protected_member
  Premium.i.notifyListeners();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Puente puente;
  late _Rep r;
  late PantallaBloqueoCaudal p;

  Future<void> armar({bool elegida = true, bool donador = true}) async {
    SharedPreferences.setMockInitialValues({PantallaBloqueoCaudal.clavePref: elegida});
    _premium(donador);
    puente = _Puente();
    r = _Rep();
    p = PantallaBloqueoCaudal(
      puente: puente,
      soloAndroid: false,
      cargarLetra: (x) async => x['clave'] == 'yt:1'
          ? {
              'lineas': [
                [1000, 'Primera línea'],
                [4000, 'Segunda línea'],
                [8000, 'Tercera'],
              ],
            }
          : null,
    );
    await p.leerAjuste();
    p.enlazarCon(
      cambios: r,
      posicion: r.posicion,
      actual: () => r.actual,
      sonando: () => r.sonando,
      parado: () => r.actual == null,
    );
    await Future<void>.delayed(Duration.zero);
  }

  tearDown(() {
    p.soltar();
    Premium.i.reiniciar();
  });

  test('apagada por defecto: nada va a Android', () async {
    SharedPreferences.setMockInitialValues({});
    _premium(true);
    puente = _Puente();
    p = PantallaBloqueoCaudal(puente: puente, soloAndroid: false, cargarLetra: (_) async => null);
    await p.leerAjuste();
    expect(p.elegida.value, isFalse);
    r = _Rep();
    p.enlazarCon(cambios: r, posicion: r.posicion, actual: () => r.actual, sonando: () => r.sonando, parado: () => r.actual == null);
    r.poner(Map.of(cancion));
    await Future<void>.delayed(Duration.zero);
    expect(puente.llamadas, isEmpty);
  });

  test('encendida: canción, estado y versos solo cuando cambian (con el desfase de la letra)', () async {
    await armar();
    expect(puente.de('configurar'), [true]);
    r.poner(Map.of(cancion));
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    final canciones = puente.de('cancion').cast<Map>().toList();
    expect(canciones.first['titulo'], 'Uno');
    expect(canciones.first['caratula'], 'https://i/1.jpg');
    expect(canciones.last['hay_letra'], isTrue);
    expect(puente.de('estado'), [true]);
    // antes del primer verso: una nota y el que viene
    expect(puente.de('verso').last, {'anterior': '', 'linea': '♪', 'siguiente': 'Primera línea'});
    final antes = puente.llamadas.length;
    r.posicion.value = const Duration(milliseconds: 1500);
    r.posicion.value = const Duration(milliseconds: 1800);
    r.posicion.value = const Duration(milliseconds: 2500);
    expect(puente.llamadas.length, antes + 1, reason: 'un mensaje por verso, no por tic');
    expect(puente.de('verso').last, {'anterior': '', 'linea': 'Primera línea', 'siguiente': 'Segunda línea'});
    r.posicion.value = const Duration(milliseconds: 4200);
    expect(puente.de('verso').last, {'anterior': 'Primera línea', 'linea': 'Segunda línea', 'siguiente': 'Tercera'});
    // el desfase que usa el reproductor también vale aquí
    LetrasCache.i.ponerDesfase('yt:1', -500);
    addTearDown(() => LetrasCache.i.ponerDesfase('yt:1', 0));
    r.posicion.value = const Duration(milliseconds: 8300);
    expect((puente.de('verso').last as Map)['linea'], 'Segunda línea');
    r.posicion.value = const Duration(milliseconds: 8600);
    expect((puente.de('verso').last as Map)['linea'], 'Tercera');
    // pausa
    r.sonando = false;
    r.notifyListeners();
    expect(puente.de('estado').last, isFalse);
    // se para: Android cierra la pantalla
    r.poner(null);
    expect(puente.llamadas.last.$1, 'quitar');
  });

  test('una canción sin letra igual se manda (carátula y controles)', () async {
    await armar();
    r.poner({'clave': 'yt:9', 'titulo': 'Sin letra'});
    await Future<void>.delayed(Duration.zero);
    expect(puente.de('cancion').cast<Map>().last['hay_letra'], isFalse);
    expect(puente.de('verso'), isEmpty);
  });

  test('sin beneficios no se enciende aunque esté elegida', () async {
    await armar(donador: false);
    r.poner(Map.of(cancion));
    await Future<void>.delayed(Duration.zero);
    expect(puente.llamadas, isEmpty);
    expect(p.activa, isFalse);
  });

  test('si se pierden los beneficios se apaga sola (y queda apagada)', () async {
    await armar();
    r.poner(Map.of(cancion));
    await Future<void>.delayed(Duration.zero);
    _premium(false);
    await Future<void>.delayed(Duration.zero);
    expect(puente.de('configurar').last, isFalse);
    expect(p.elegida.value, isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(PantallaBloqueoCaudal.clavePref), isFalse);
    _premium(true);
    await Future<void>.delayed(Duration.zero);
    expect(puente.de('configurar').last, isFalse, reason: 'no vuelve a encenderse sola');
  });

  test('si el teléfono la bloquea, se recuerda para explicarlo; al abrirse bien, se olvida', () async {
    await armar();
    puente.alAvisar!('bloqueada');
    await Future<void>.delayed(Duration.zero);
    expect(p.bloqueadaPorTelefono.value, isTrue);
    puente.alAvisar!('abierta');
    await Future<void>.delayed(Duration.zero);
    expect(p.bloqueadaPorTelefono.value, isFalse);
  });

  testWidgets('la sección: vista previa, interruptor con candado sin beneficios y aviso si el teléfono la bloquea',
      (t) async {
    SharedPreferences.setMockInitialValues({});
    _premium(false);
    final c = PantallaBloqueoCaudal(puente: _Puente(), soloAndroid: false);
    var bloqueos = 0;
    await t.pumpWidget(MaterialApp(
      theme: temaCaudal(),
      home: Scaffold(body: ListView(children: [SeccionPantallaBloqueo(control: c, alBloqueado: () => bloqueos++)])),
    ));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.byType(MiniPantallaBloqueo), findsOneWidget);
    expect(find.text('Apagada'), findsOneWidget);
    final f = find.bySemanticsLabel(RegExp('bloqueado: exclusivo de donadores'));
    await t.tap(f);
    await t.pump();
    expect(bloqueos, 1);
    expect(c.elegida.value, isFalse);

    _premium(true);
    await t.pump();
    await t.tap(find.bySemanticsLabel('Letra en la pantalla de bloqueo'));
    await t.pump(const Duration(milliseconds: 100));
    expect(c.elegida.value, isTrue);
    expect(find.text('Encendida'), findsOneWidget);
    c.bloqueadaPorTelefono.value = true;
    await t.pump();
    expect(find.text('Tu teléfono no dejó que se abra sola'), findsOneWidget);
    // los versos de la vista previa cambian solos
    final antes = find.text(MiniPantallaBloqueo.versos[0]);
    expect(antes, findsOneWidget);
    await t.pump(const Duration(milliseconds: 2700));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text(MiniPantallaBloqueo.versos[1]).evaluate().isNotEmpty, isTrue);
    await t.pumpWidget(const SizedBox());
    Premium.i.reiniciar();
  });
}
