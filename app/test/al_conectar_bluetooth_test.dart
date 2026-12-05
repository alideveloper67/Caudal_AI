import 'package:caudal/coche/coche_bluetooth.dart';
import 'package:caudal/nucleo/letra_pantalla_bloqueo.dart';
import 'package:caudal/nucleo/plataforma.dart';
import 'package:caudal/reproduccion/al_conectar_bluetooth.dart';
import 'package:caudal/reproduccion/reproductor.dart' show EstadoRepro;
import 'package:caudal/reproduccion/widget_letra.dart';
import 'package:caudal/ui/paginas/al_conectar_bluetooth_ajuste.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _BtFalso implements FuenteBluetooth {
  _BtFalso(this.lista);
  final List<DispositivoBt> lista;
  @override
  bool get disponible => true;
  @override
  Future<bool> hayPermiso() async => true;
  @override
  Future<bool> pedirPermiso() async => true;
  @override
  Future<void> abrirAjustesDeLaApp() async {}
  @override
  Future<List<DispositivoBt>> emparejados() async => lista;
  @override
  Future<List<DispositivoBt>> conectados() async => const [];
  @override
  Stream<EventoBt> get cambios => const Stream.empty();
}

class _PuenteWidget extends PuenteWidgetLetra {
  final mostrados = <Map<String, Object?>>[];
  int quitados = 0;
  @override
  Future<void> mostrar(Map<String, Object?> datos) async => mostrados.add(Map.of(datos));
  @override
  Future<void> quitar() async => quitados++;
}

class _Rep extends ChangeNotifier {
  Map<String, dynamic>? actual;
  final posicion = ValueNotifier(Duration.zero);
  void poner(Map<String, dynamic>? p) {
    actual = p;
    notifyListeners();
  }
}

const _coche = DispositivoBt(direccion: 'AA:BB', nombre: 'Radio', esCoche: true, esAudio: true);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(AlConectarBluetooth.reiniciar);

  group('Al conectar el Bluetooth: la opción', () {
    test('por defecto no hace nada', () async {
      SharedPreferences.setMockInitialValues({});
      expect(await AlConectarBluetooth.leer(), AccionBluetooth.nada);
    });

    test('«Abrir el modo coche» es el interruptor de siempre del modo coche (no se duplica)', () async {
      SharedPreferences.setMockInitialValues({});
      await AlConectarBluetooth.guardar(AccionBluetooth.coche, bt: _BtFalso([_coche]));
      final p = await SharedPreferences.getInstance();
      expect(p.getBool(PreferenciasCoche.claveAbrirSolo), isTrue, reason: 'lo lee CocheReceptor.kt');
      expect((await PreferenciasCoche.cargar()).contiene('AA:BB'), isTrue,
          reason: 'sin coche elegido se marcan los que parecen de coche');
      expect(await AlConectarBluetooth.leer(), AccionBluetooth.coche);

      await AlConectarBluetooth.guardar(AccionBluetooth.seguir, bt: _BtFalso([_coche]));
      expect(p.getBool(PreferenciasCoche.claveAbrirSolo), isFalse);
      expect(p.getString(AlConectarBluetooth.claveAccion), 'seguir');
      expect(await AlConectarBluetooth.leer(), AccionBluetooth.seguir);
    });

    test('si se enciende el modo coche desde su pantalla, manda él', () {
      expect(AlConectarBluetooth.efectiva(abrirCocheSolo: true, guardada: 'seguir'), AccionBluetooth.coche);
      expect(AlConectarBluetooth.efectiva(abrirCocheSolo: false, guardada: 'seguir'), AccionBluetooth.seguir);
      expect(AlConectarBluetooth.efectiva(abrirCocheSolo: false, guardada: 'coche'), AccionBluetooth.nada);
      expect(AlConectarBluetooth.efectiva(abrirCocheSolo: false, guardada: null), AccionBluetooth.nada);
    });

    test('solo pide el permiso de dispositivos cercanos cuando hace falta', () {
      expect(AlConectarBluetooth.necesitaPermiso(AccionBluetooth.nada), isFalse);
      expect(AlConectarBluetooth.necesitaPermiso(AccionBluetooth.seguir), isTrue);
      expect(AlConectarBluetooth.necesitaPermiso(AccionBluetooth.coche), isTrue);
    });
  });

  group('Caudal cerrado: la marca de CocheReceptor.kt', () {
    test('sin marca, el botón en frío se sigue ignorando', () async {
      SharedPreferences.setMockInitialValues({});
      expect(await AlConectarBluetooth.tomarPermisoEnFrio(), isFalse);
    });

    test('una marca reciente vale UNA vez y se borra', () async {
      final ahora = DateTime(2026, 12, 5, 10);
      SharedPreferences.setMockInitialValues(
          {AlConectarBluetooth.claveMarca: ahora.millisecondsSinceEpoch - 3000});
      expect(await AlConectarBluetooth.tomarPermisoEnFrio(ahora: ahora), isTrue);
      expect(await AlConectarBluetooth.tomarPermisoEnFrio(ahora: ahora), isFalse);
      final p = await SharedPreferences.getInstance();
      expect(p.getInt(AlConectarBluetooth.claveMarca), isNull);
    });

    test('una marca vieja (más de 20 s) no vale', () async {
      final ahora = DateTime(2026, 12, 5, 10);
      SharedPreferences.setMockInitialValues(
          {AlConectarBluetooth.claveMarca: ahora.millisecondsSinceEpoch - 25000});
      expect(await AlConectarBluetooth.tomarPermisoEnFrio(ahora: ahora), isFalse);
    });

    test('elegir otra opción borra una marca pendiente', () async {
      SharedPreferences.setMockInitialValues({AlConectarBluetooth.claveMarca: DateTime.now().millisecondsSinceEpoch});
      await AlConectarBluetooth.guardar(AccionBluetooth.nada, bt: _BtFalso(const []));
      expect(await AlConectarBluetooth.tomarPermisoEnFrio(), isFalse);
    });
  });

  group('Caudal abierto o de fondo: cuándo sigue', () {
    bool decide({String? antes = 'altavoz', String ahora = 'bluetooth', AccionBluetooth a = AccionBluetooth.seguir,
            EstadoRepro e = EstadoRepro.pausa, bool hay = true}) =>
        AlConectarBluetooth.debeSeguir(antes: antes, ahora: ahora, accion: a, estado: e, hayCancion: hay);

    test('del altavoz a unos audífonos Bluetooth, con algo en pausa: sigue', () {
      expect(decide(), isTrue);
      expect(decide(antes: 'audifonos'), isTrue);
      expect(decide(e: EstadoRepro.parado), isTrue);
    });

    test('con «No hacer nada» o «modo coche» no suena nada', () {
      expect(decide(a: AccionBluetooth.nada), isFalse);
      expect(decide(a: AccionBluetooth.coche), isFalse);
    });

    test('no al abrir Caudal con los audífonos ya puestos, ni si ya suena, ni sin canción', () {
      expect(decide(antes: null), isFalse, reason: 'primera lectura de la salida');
      expect(decide(antes: 'bluetooth'), isFalse);
      expect(decide(ahora: 'altavoz'), isFalse);
      expect(decide(e: EstadoRepro.sonando), isFalse);
      expect(decide(hay: false), isFalse);
    });
  });

  group('Widget grande con la letra', () {
    setUp(() => Plataforma.forzada = TargetPlatform.android);
    tearDown(() => Plataforma.forzada = null);

    const cancion = {'clave': 'yt:1', 'titulo': 'Uno', 'artista': 'A'};

    Future<(LetraWidget, _PuenteWidget, _Rep)> armar({required bool hayWidget, Map<String, dynamic>? letra}) async {
      SharedPreferences.setMockInitialValues({LetraEnBloqueo.clavePref: false});
      final puente = _PuenteWidget();
      final r = _Rep();
      final l = LetraWidget(puente: puente, cargarLetra: (_) async => letra, hayWidget: () async => hayWidget);
      l.enlazarCon(
        cambios: r,
        posicion: r.posicion,
        actual: () => r.actual,
        sonando: () => true,
        parado: () => r.actual == null,
      );
      await Future<void>.delayed(Duration.zero);
      return (l, puente, r);
    }

    final letra = {
      'lineas': [
        [1000, 'Primera línea'],
        [4000, 'Segunda línea'],
      ],
    };

    test('sin widget puesto no calcula nada (aunque la letra del bloqueo esté apagada o no)', () async {
      final (l, puente, r) = await armar(hayWidget: false, letra: letra);
      r.poner(Map.of(cancion));
      await Future<void>.delayed(Duration.zero);
      r.posicion.value = const Duration(seconds: 2);
      expect(l.activa.value, isFalse);
      expect(puente.mostrados, isEmpty);
    });

    test('con widget: manda solo cuando cambia de verso, con el siguiente', () async {
      final (l, puente, r) = await armar(hayWidget: true, letra: letra);
      expect(l.activa.value, isTrue);
      r.poner(Map.of(cancion));
      await Future<void>.delayed(Duration.zero);
      r.posicion.value = const Duration(milliseconds: 1500);
      r.posicion.value = const Duration(milliseconds: 2500);
      r.posicion.value = const Duration(milliseconds: 3500);
      final versos = puente.mostrados.map((m) => m['linea']).where((x) => x != '♪').toList();
      expect(versos, ['Primera línea'], reason: 'tres tics en el mismo verso = un solo envío');
      expect(puente.mostrados.last['siguiente'], 'Segunda línea');
      r.posicion.value = const Duration(milliseconds: 4200);
      expect(puente.mostrados.last['linea'], 'Segunda línea');
    });

    test('el widget se quita: deja de mandar', () async {
      final (l, puente, r) = await armar(hayWidget: true, letra: letra);
      r.poner(Map.of(cancion));
      await Future<void>.delayed(Duration.zero);
      r.posicion.value = const Duration(milliseconds: 1500);
      await l.poner(false);
      final antes = puente.mostrados.length;
      r.posicion.value = const Duration(milliseconds: 4500);
      expect(puente.mostrados.length, antes);
      expect(puente.quitados, greaterThan(0));
    });
  });

  group('Ajustes › Sonido', () {
    setUp(() => Plataforma.forzada = TargetPlatform.android);
    tearDown(() => Plataforma.forzada = null);

    testWidgets('elegir «Seguir con lo último» lo guarda y lo enseña', (t) async {
      SharedPreferences.setMockInitialValues({});
      await t.pumpWidget(MaterialApp(
        home: Scaffold(body: AjusteAlConectarBluetooth(fuente: _BtFalso(const [_coche]))),
      ));
      await t.pumpAndSettle();
      expect(find.text('Al conectar el Bluetooth'), findsOneWidget);
      expect(find.textContaining('No hacer nada'), findsOneWidget);

      await t.tap(find.text('Al conectar el Bluetooth'));
      await t.pumpAndSettle();
      await t.tap(find.text('Seguir con lo último'));
      await t.pumpAndSettle();

      expect(await AlConectarBluetooth.leer(), AccionBluetooth.seguir);
      expect(find.textContaining('Seguir con lo último'), findsOneWidget);
    });

    testWidgets('en iPhone no sale', (t) async {
      Plataforma.forzada = TargetPlatform.iOS;
      await t.pumpWidget(const MaterialApp(home: Scaffold(body: AjusteAlConectarBluetooth())));
      expect(find.text('Al conectar el Bluetooth'), findsNothing);
    });
  });
}
