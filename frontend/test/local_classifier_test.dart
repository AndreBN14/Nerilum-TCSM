import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:frontend/data/datasources/onnx_local_classifier.dart';
import 'package:frontend/domain/models/local_estimate.dart';

Uint8List _pngBytes(img.Image image) =>
    Uint8List.fromList(img.encodePng(image));

img.Image _solid(int width, int height, img.ColorRgb8 color) {
  final image = img.Image(width: width, height: height);
  for (final pixel in image) {
    pixel.set(color);
  }
  return image;
}

/// Imagen 20x16 determinista: la misma que generó la referencia del backend
/// (test/fixtures/cam/overlay_reference.png).
img.Image _miniOriginal() {
  final image = img.Image(width: 20, height: 16);
  for (final pixel in image) {
    pixel.set(
      img.ColorRgb8(
        (pixel.x * 12) % 256,
        (pixel.y * 15) % 256,
        ((pixel.x + pixel.y) * 7) % 256,
      ),
    );
  }
  return image;
}

/// Escenario mini de paridad: mismo heat y geometría que usó el backend.
const miniHeatValues = [
  0, 0, 0, 0, 0, 0, 0, 0, //
  0, 5, 10, 16, 21, 26, 31, 36, //
  0, 10, 21, 31, 42, 52, 62, 73, //
  0, 16, 31, 47, 62, 78, 94, 109, //
  0, 21, 42, 62, 83, 104, 125, 146, //
  0, 26, 52, 78, 104, 130, 156, 182, //
  0, 31, 62, 94, 125, 156, 187, 219, //
  0, 36, 73, 109, 146, 182, 219, 255, //
];

void main() {
  group('preprocessClassificationToTensor (paridad con inference.py)', () {
    test('imagen sólida roja: canal R en 1.0 y G/B en 0.0', () {
      final tensor = preprocessClassificationToTensor(
        _pngBytes(_solid(300, 200, img.ColorRgb8(255, 0, 0))),
      );
      expect(tensor.length, 3 * 224 * 224);
      for (var plane = 0; plane < 3; plane++) {
        final value = plane == 0 ? 1.0 : 0.0;
        for (var i = plane * 224 * 224; i < (plane + 1) * 224 * 224; i++) {
          expect(tensor[i], closeTo(value, 1e-6));
        }
      }
    });

    test('layout NCHW: mitad izquierda roja y mitad derecha azul', () {
      final image = img.Image(width: 224, height: 224);
      for (final pixel in image) {
        pixel.set(pixel.x < 112
            ? img.ColorRgb8(255, 0, 0)
            : img.ColorRgb8(0, 0, 255));
      }
      final tensor = preprocessClassificationToTensor(_pngBytes(image));
      const size = 224;
      final plane = size * size;
      for (var y = 0; y < size; y++) {
        for (var x = 0; x < size; x++) {
          final r = tensor[y * size + x];
          final b = tensor[2 * plane + y * size + x];
          if (x < 112) {
            expect(r, closeTo(1.0, 1e-6));
            expect(b, closeTo(0.0, 1e-6));
          } else {
            expect(r, closeTo(0.0, 1e-6));
            expect(b, closeTo(1.0, 1e-6));
          }
        }
      }
    });

    test('paisaje 640x480: escala del lado corto y recorte central', () {
      // Python: scale = 224/480 -> (round(640*scale), 224) = (299, 224);
      // left = (299-224)//2 = 37, top = 0.
      final image = img.Image(width: 640, height: 480);
      for (final pixel in image) {
        pixel.set(img.ColorRgb8(255, 255, 255));
      }
      // Bloque rojo 8x8 centrado en (150, 240): tras escalar pasa a ~(70, 112)
      // y sobrevive al recorte central (que elimina 37 px por lado).
      for (var y = 236; y <= 243; y++) {
        for (var x = 146; x <= 153; x++) {
          image.setPixelRgba(x, y, 255, 0, 0, 255);
        }
      }
      final tensor = preprocessClassificationToTensor(_pngBytes(image));
      const size = 224;
      final rAtMark = tensor[112 * size + 33];
      final bAtMark = tensor[2 * size * size + 112 * size + 33];
      expect(rAtMark, greaterThan(0.95));
      expect(bAtMark, lessThan(0.05));
      for (final value in tensor) {
        expect(value, inInclusiveRange(0.0, 1.0));
      }
    });

    test('imagen pequeña 100x100 se escala hacia arriba a 224', () {
      final tensor = preprocessClassificationToTensor(
        _pngBytes(_solid(100, 100, img.ColorRgb8(0, 255, 0))),
      );
      expect(tensor.length, 3 * 224 * 224);
      for (var i = 224 * 224; i < 2 * 224 * 224; i++) {
        expect(tensor[i], closeTo(1.0, 1e-6));
      }
    });

    test('bytes que no son imagen lanzan FormatException', () {
      expect(
        () => preprocessClassificationToTensor(Uint8List.fromList([1, 2, 3])),
        throwsFormatException,
      );
    });

    test('la geometría del recorte coincide con la del backend', () {
      // 300x260 con size=224: scale 224/260 -> (258, 224); left 17, top 0
      // (verificado contra preprocess_classification de inference.py).
      final result = preprocessClassification(
        _pngBytes(_solid(300, 260, img.ColorRgb8(10, 20, 30))),
        size: 224,
      );
      expect(result.originalRgb.width, 300);
      expect(result.originalRgb.height, 260);
      expect(result.geometry.scaledWidth, 258);
      expect(result.geometry.scaledHeight, 224);
      expect(result.geometry.left, 17);
      expect(result.geometry.top, 0);
    });
  });

  group('matemática del CAM (paridad con cam.py)', () {
    test('percentil con interpolación lineal como np.percentile', () {
      expect(percentile([1, 2, 3, 4, 5], 0.99), closeTo(4.96, 1e-9));
      expect(percentile([1, 2, 3, 4, 5], 0.5), closeTo(3.0, 1e-9));
      expect(percentile([7.0], 0.99), 7.0);
    });

    test('camFromActivations: ReLU(W[c] · A) con pesos artesanales', () {
      // 2 clases x 3 canales; A de 2x2 por canal.
      final weights = Float32List.fromList([
        1, 0, -1, // clase 0
        0.5, 2, 0, // clase 1
      ]);
      final activations = Float32List.fromList([
        // canal 0
        1, 2, 3, 4,
        // canal 1 (todo cero)
        0, 0, 0, 0,
        // canal 2
        5, 5, 5, 5,
      ]);
      final cam0 = camFromActivations(
        weights: weights,
        classIndex: 0,
        channels: 3,
        activations: activations,
        area: 4,
      );
      // A0 - A2 es negativo en las cuatro celdas -> ReLU las anula.
      for (var i = 0; i < 4; i++) {
        expect(cam0[i], closeTo(0.0, 1e-6));
      }

      final cam1 = camFromActivations(
        weights: weights,
        classIndex: 1,
        channels: 3,
        activations: activations,
        area: 4,
      );
      final expected1 = [0.5, 1.0, 1.5, 2.0];
      for (var i = 0; i < 4; i++) {
        expect(cam1[i], closeTo(expected1[i], 1e-6));
      }
    });

    test('jetColor replica la aproximación de heatmap.py', () {
      final zero = jetColor(0.0);
      expect(zero.r, closeTo(0.0, 1e-9));
      expect(zero.g, closeTo(0.0, 1e-9));
      expect(zero.b, closeTo(0.5, 1e-9));

      final half = jetColor(0.5);
      expect(half.r, closeTo(0.5, 1e-9));
      expect(half.g, closeTo(1.0, 1e-9));
      expect(half.b, closeTo(0.5, 1e-9));

      final one = jetColor(1.0);
      expect(one.r, closeTo(0.5, 1e-9));
      expect(one.g, closeTo(0.0, 1e-9));
      expect(one.b, closeTo(0.0, 1e-9));
    });

    test('overlay de paridad contra la referencia del backend', () {
      // Misma imagen, heat y geometría que produjeron
      // test/fixtures/cam/overlay_reference.png con heatmap.py.
      final overlay = buildAttentionOverlayPng(
        originalRgb: _miniOriginal(),
        heat: miniHeatValues,
        heatSize: 8,
        geometry: const CropGeometry(
          scaledWidth: 10,
          scaledHeight: 8,
          left: 1,
          top: 0,
        ),
      );
      final rendered = img.decodeImage(overlay)!;
      final referenceBytes =
          File('test/fixtures/cam/overlay_reference.png').readAsBytesSync();
      final reference = img.decodeImage(referenceBytes)!;
      expect(rendered.width, reference.width);
      expect(rendered.height, reference.height);

      // PIL y package:image difieren levemente en el bilinear del reescalado;
      // el criterio es que la diferencia media quede muy por debajo de 1/255
      // y que ningún píxel se desvíe de forma visible.
      var total = 0.0;
      var worst = 0.0;
      for (var y = 0; y < reference.height; y++) {
        for (var x = 0; x < reference.width; x++) {
          final a = rendered.getPixel(x, y);
          final b = reference.getPixel(x, y);
          final diff =
              ((a.r - b.r).abs() + (a.g - b.g).abs() + (a.b - b.b).abs()) /
                  3.0;
          total += diff;
          if (diff > worst) worst = diff;
        }
      }
      final mean = total / (reference.width * reference.height);
      expect(mean, lessThan(1.0), reason: 'diferencia media con la referencia');
      expect(worst, lessThan(24.0), reason: 'peor píxel con la referencia');
    });
  });

  group('OnnxLocalClassifier con runner falso', () {
    const classes = [
      'MildDemented',
      'ModerateDemented',
      'NonDemented',
      'VeryMildDemented',
    ];

    test('mapea índices a clases y elige la mayor probabilidad', () async {
      final classifier = OnnxLocalClassifier(
        classOrder: classes,
        modelName: 'yolov5-cls',
        modelVersion: 'v1.0',
        inputSize: 224,
        runner: (tensor, inputSize) async {
          expect(tensor.length, 3 * inputSize * inputSize);
          return const LocalModelOutput([0.10, 0.20, 0.60, 0.10]);
        },
      );
      final estimate = await classifier.classify(
        _pngBytes(_solid(300, 200, img.ColorRgb8(128, 128, 128))),
      );
      expect(estimate, isNotNull);
      expect(estimate!.category, 'NonDemented');
      expect(estimate.probability, closeTo(0.60, 1e-9));
      expect(estimate.scores.keys, containsAll(classes));
      expect(estimate.modelName, 'yolov5-cls');
      expect(LocalEstimate.disclaimer, contains('orientativo'));
      // Sin pesos del CAM no hay mapa: la estimación sigue siendo válida.
      expect(estimate.attentionPng, isNull);
    });

    test('número de clases distinto devuelve null (modelo incompatible)',
        () async {
      final classifier = OnnxLocalClassifier(
        classOrder: classes,
        modelName: 'yolov5-cls',
        modelVersion: 'v1.0',
        runner: (tensor, inputSize) async => const LocalModelOutput([0.5, 0.5]),
      );
      final estimate = await classifier.classify(
        _pngBytes(_solid(50, 50, img.ColorRgb8(0, 0, 0))),
      );
      expect(estimate, isNull);
    });

    test('con pesos y activaciones genera el mapa de atención', () async {
      // Escenario mini: 20x16 con size=8 -> geometría (10, 8), offset (1, 0).
      // Clases A/B; la clase B (índice 1) gana; su CAM queda positivo.
      final weights = Float32List.fromList([
        -1, -1, -1, // clase 0: siempre negativa -> ReLU 0
        1, 1, 1, // clase 1
      ]);
      final activations = Float32List.fromList([
        1, 0, 0, 1, // canal 0
        0, 1, 1, 0, // canal 1
        1, 1, 0, 0, // canal 2
      ]);
      final classifier = OnnxLocalClassifier(
        classOrder: const ['A', 'B'],
        modelName: 'yolov5-cls',
        modelVersion: 'v1.0',
        inputSize: 8,
        attentionWeights: weights,
        runner: (tensor, inputSize) async {
          expect(inputSize, 8);
          return LocalModelOutput([0.25, 0.75], activations: activations);
        },
      );
      final estimate = await classifier.classify(_pngBytes(_miniOriginal()));
      expect(estimate, isNotNull);
      expect(estimate!.category, 'B');
      expect(estimate.attentionPng, isNotNull);
      final decoded = img.decodeImage(estimate.attentionPng!)!;
      expect(decoded.width, 20);
      expect(decoded.height, 16);
      // Fuera del recorte (columnas < 2) el lienzo es negro: gamma=0, alpha=0
      // y el píxel queda igual al original (aquí (0,5) = (0, 75, 35)).
      final corner = decoded.getPixel(0, 5);
      expect(corner.b, greaterThan(corner.r));
    });
  });

  group('flattenDoubles', () {
    test('aplana [[p]] y [p] por igual', () {
      final nested = flattenDoubles([
        [0.1, 0.2, 0.3, 0.4]
      ]);
      final flat = flattenDoubles([0.1, 0.2, 0.3, 0.4]);
      expect(nested.length, 4);
      expect(flat.length, 4);
      for (var i = 0; i < 4; i++) {
        expect(nested[i], closeTo(flat[i], 1e-9));
      }
    });
  });
}
