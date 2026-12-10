import 'dart:typed_data';

import 'package:caudal/nucleo/mascota_app.dart';
import 'package:caudal/nucleo/mascota_hecha.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

/// Un dibujo de prueba: un círculo rojo con un ojo blanco sobre un fondo [fondo] parejo.
Uint8List _dibujo({img.Color? fondo, int w = 300, int h = 240, bool png = true}) {
  final im = img.Image(width: w, height: h, numChannels: 4);
  img.fill(im, color: fondo ?? img.ColorRgba8(240, 240, 240, 255));
  img.fillCircle(im, x: w ~/ 2, y: h ~/ 2, radius: 80, color: img.ColorRgba8(220, 30, 40, 255));
  // dentro del personaje, del MISMO color que el fondo: no debe borrarse (no toca el borde)
  img.fillCircle(im, x: w ~/ 2 - 25, y: h ~/ 2 - 20, radius: 12, color: fondo ?? img.ColorRgba8(240, 240, 240, 255));
  return Uint8List.fromList(png ? img.encodePng(im) : img.encodeJpg(im, quality: 95));
}

void main() {
  test('quita el fondo liso pero no lo de dentro del personaje', () {
    final h = hacerMascota(PedidoMascota(_dibujo()));
    expect(h.sinFondo, isTrue);
    final grande = img.decodePng(h.grande)!;
    // recortado al personaje (el círculo mide 161 px)
    expect(grande.width, inInclusiveRange(150, 175));
    expect(grande.height, inInclusiveRange(150, 175));
    // esquina: transparente; centro: rojo opaco; el ojo claro de dentro sigue ahí
    expect(grande.getPixel(2, 2).a, 0);
    final c = grande.getPixel(grande.width ~/ 2, grande.height ~/ 2 + 30);
    expect(c.a, 255);
    expect(c.r, greaterThan(180));
    final ojo = grande.getPixel(grande.width ~/ 2 - 25, grande.height ~/ 2 - 20);
    expect(ojo.a, 255);
    expect(ojo.g, greaterThan(200));
  });

  test('también con un JPG (sin canal alfa)', () {
    final h = hacerMascota(PedidoMascota(_dibujo(png: false, fondo: img.ColorRgba8(30, 120, 220, 255))));
    expect(h.sinFondo, isTrue);
  });

  test('la hoja trae 4 cuadros del tamaño declarado', () {
    for (final pixel in [false, true]) {
      final h = hacerMascota(PedidoMascota(_dibujo(), pixel: pixel));
      final hoja = img.decodePng(h.hoja)!;
      expect(h.cuadros, 4);
      expect(h.densidad, pixel ? 2 : 4);
      expect(hoja.width, h.ancho * h.densidad * h.cuadros);
      expect(hoja.height, h.alto * h.densidad);
      expect(h.alto, inInclusiveRange(40, 60));
      // en el aire (cuadro 1) el dibujo está más arriba que de pie (cuadro 0)
      int pie(int cuadro) {
        final x = (cuadro * h.ancho + h.ancho / 2).round() * h.densidad;
        for (var y = hoja.height - 1; y >= 0; y--) {
          if (hoja.getPixel(x, y).a > 16) return y;
        }
        return -1;
      }
      expect(pie(1), lessThan(pie(0)));
      if (pixel) {
        // pixel art: sin bordes a medias
        expect(hoja.every((p) => p.a == 0 || p.a == 255), isTrue);
      }
    }
  });

  test('una foto revuelta se queda como pegatina (no se come el personaje)', () {
    final im = img.Image(width: 200, height: 160, numChannels: 4);
    for (final p in im) {
      p
        ..r = (p.x * 37 + p.y * 11) % 256
        ..g = (p.x * 7 + p.y * 53) % 256
        ..b = (p.x * 91 + p.y * 3) % 256
        ..a = 255;
    }
    final h = hacerMascota(PedidoMascota(Uint8List.fromList(img.encodePng(im))));
    expect(h.sinFondo, isFalse);
    final grande = img.decodePng(h.grande)!;
    expect(grande.width, 200);
    expect(grande.getPixel(0, 0).a, 0); // esquina redondeada
    expect(grande.getPixel(100, 80).a, 255);
  });

  test('una imagen ilegible da un error claro', () {
    expect(() => hacerMascota(PedidoMascota(Uint8List.fromList([1, 2, 3]))), throwsFormatException);
  });

  test('mascotita propia: solo de su dueño salvo que sea para todos', () {
    String url(String r) => 'https://x/storage/v1/object/public/avatares/$r';
    final mia = Mascota.desdePropia({
      'id': 'abc', 'user_id': 'u1', 'nombre': 'Gatito', 'hoja': 'u1/mascotas/1.png',
      'grande': 'u1/mascotas/1_grande.png', 'ancho': 50, 'alto': 52, 'cuadros': 4, 'densidad': 4,
      'para_todos': false, 'mia': true,
    }, url)!;
    expect(mia.clave, 'propia_abc');
    expect(mia.esPropia, isTrue);
    expect(mia.esDe('u1'), isTrue);
    expect(mia.esDe('u2'), isFalse);
    expect(mia.url, url('u1/mascotas/1.png'));
    expect(mia.urlGrande, url('u1/mascotas/1_grande.png'));

    final todos = Mascota.desdePropia({'id': 'z', 'user_id': 'u1', 'hoja': 'u1/mascotas/2.png', 'para_todos': true}, url)!;
    expect(todos.esExclusiva, isFalse);

    // guardada en el teléfono y leída de nuevo: igual
    final otra = Mascota.desdeGuardada(mia.jsonPropia)!;
    expect(otra.clave, mia.clave);
    expect(otra.url, mia.url);
    expect(otra.urlGrande, mia.urlGrande);
    expect(otra.esDe('u1'), isTrue);
    expect(otra.esDe('u2'), isFalse);
    expect(otra.mia, isTrue);
  });
}
