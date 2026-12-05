import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';
import 'package:image/image.dart' as img;

import '../../domain/models/local_estimate.dart';
import '../../domain/repositories/local_classifier.dart';

/// Salida del modelo local: puntuaciones (softmax ya integrado en el grafo) y,
/// si el artefacto es `best_cam.onnx`, las activaciones de la última conv.
class LocalModelOutput {
  const LocalModelOutput(this.scores, {this.activations});

  final List<double> scores;

  /// Activaciones [C, h, w] aplanadas, tal como salen del runtime.
  final Float32List? activations;
}

/// Ejecuta el tensor NCHW por el modelo y devuelve puntuaciones (+ mapas).
typedef ClassificationTensorRunner
    = Future<LocalModelOutput> Function(Float32List tensor, int inputSize);

/// Geometría del recorte central: cómo proyectar un mapa de `size` píxeles
/// de vuelta sobre la imagen original (igual que `heatmap.py`).
class CropGeometry {
  const CropGeometry({
    required this.scaledWidth,
    required this.scaledHeight,
    required this.left,
    required this.top,
  });

  final int scaledWidth;
  final int scaledHeight;
  final int left;
  final int top;
}

/// Resultado completo del preprocesado.
class ClassificationPreprocess {
  const ClassificationPreprocess({
    required this.originalRgb,
    required this.tensor,
    required this.geometry,
  });

  /// Imagen original convertida a RGB (sin escalar): base del overlay.
  final img.Image originalRgb;

  /// Tensor NCHW float32 en [0, 1].
  final Float32List tensor;

  final CropGeometry geometry;
}

/// Preprocesado idéntico al del backend (`back/app/services/inference.py`,
/// `preprocess_classification` con `resize_mode=center_crop`):
/// RGB -> escalar el lado corto a [size] (bilinear) -> recorte central
/// [size]x[size] -> float32 en [0, 1] -> NCHW.
///
/// Sin normalización de media/varianza: `Normalize(mean=0, std=1)` del
/// pipeline de referencia es la identidad y no se aplica.
ClassificationPreprocess preprocessClassification(
  Uint8List bytes, {
  int size = 224,
}) {
  img.Image? decoded;
  try {
    decoded = img.decodeImage(bytes);
  } catch (_) {
    // package:image v4 lanza (en vez de devolver null) con bytes corruptos.
    throw const FormatException('La imagen no se puede decodificar.');
  }
  if (decoded == null) {
    throw const FormatException('La imagen no se puede decodificar.');
  }
  final originalRgb = decoded.convert(numChannels: 3);
  var work = originalRgb;
  final scale = size / math.min(work.width, work.height);
  final scaledWidth = math.max(1, (work.width * scale).round());
  final scaledHeight = math.max(1, (work.height * scale).round());
  work = img.copyResize(
    work,
    width: scaledWidth,
    height: scaledHeight,
    // v4 de package:image llama "linear" al bilinear.
    interpolation: img.Interpolation.linear,
  );
  final left = (work.width - size) ~/ 2;
  final top = (work.height - size) ~/ 2;
  work = img.copyCrop(work, x: left, y: top, width: size, height: size);
  final tensor = Float32List(3 * size * size);
  for (var y = 0; y < size; y++) {
    for (var x = 0; x < size; x++) {
      final pixel = work.getPixel(x, y);
      tensor[(0 * size + y) * size + x] = pixel.r / 255.0;
      tensor[(1 * size + y) * size + x] = pixel.g / 255.0;
      tensor[(2 * size + y) * size + x] = pixel.b / 255.0;
    }
  }
  return ClassificationPreprocess(
    originalRgb: originalRgb,
    tensor: tensor,
    geometry: CropGeometry(
      scaledWidth: scaledWidth,
      scaledHeight: scaledHeight,
      left: left,
      top: top,
    ),
  );
}

/// Variante que solo devuelve el tensor (compatibilidad con pruebas).
Float32List preprocessClassificationToTensor(
  Uint8List bytes, {
  int size = 224,
}) {
  return preprocessClassification(bytes, size: size).tensor;
}

/// Percentil con interpolación lineal, como `np.percentile` (entrada ORDENADA).
double percentile(List<double> sortedValues, double q) {
  final n = sortedValues.length;
  if (n == 1) return sortedValues[0];
  final position = q * (n - 1);
  final low = position.floor();
  final high = math.min(low + 1, n - 1);
  return sortedValues[low] +
      (sortedValues[high] - sortedValues[low]) * (position - low);
}

/// CAM de una clase: `ReLU(W[c] · A)` sobre activaciones [C, h, w].
///
/// Arquitectura del clasificador: Conv -> GAP -> lineal, así que el mapa es
/// una combinación lineal de las activaciones, sin gradientes (igual que
/// `back/app/services/cam.py`).
Float32List camFromActivations({
  required Float32List weights,
  required int classIndex,
  required int channels,
  required Float32List activations,
  required int area,
}) {
  final cam = Float32List(area);
  final row = classIndex * channels;
  for (var i = 0; i < area; i++) {
    var acc = 0.0;
    for (var k = 0; k < channels; k++) {
      acc += weights[row + k] * activations[k * area + i];
    }
    cam[i] = acc > 0.0 ? acc : 0.0;
  }
  return cam;
}

/// Aproximación del colormap 'jet' sin OpenCV (réplica de `heatmap.py`).
/// `mask` en [0, 1] (ya con gamma aplicada).
({double r, double g, double b}) jetColor(double mask) {
  final x = mask.clamp(0.0, 1.0) * 4.0;
  final r = (1.5 - (x - 3.0).abs()).clamp(0.0, 1.0);
  final g = (1.5 - (x - 2.0).abs()).clamp(0.0, 1.0);
  final b = (1.5 - (x - 1.0).abs()).clamp(0.0, 1.0);
  return (r: r, g: g, b: b);
}

/// Réplica del BILINEAR de PIL para máscaras en escala de grises.
///
/// Convención verificada empíricamente contra Pillow 13 (impulsos y degradados):
/// - centro del píxel destino: `(x + 0.5) * scale - 0.5`;
/// - kernel triángulo de semiancho `max(1, scale)`;
/// - los taps fuera de la imagen se DESCARTAN (PIL no clampa coordenadas) y
///   los pesos se renormalizan;
/// - dos pasadas separables con buffer float intermedio y redondeo medio-alto.
///
/// `package:image` mapea extremos en vez de centros, lo que desplaza el mapa
/// medio píxel respecto al backend; por eso la ruta del CAM usa esta función.
List<int> resizeBilinearPilGray(
  List<int> src,
  int srcW,
  int srcH,
  int dstW,
  int dstH,
) {
  final scaleX = srcW / dstW;
  final halfX = math.max(1.0, scaleX);
  final mid = Float32List(dstW * srcH);
  for (var y = 0; y < srcH; y++) {
    for (var x = 0; x < dstW; x++) {
      final center = (x + 0.5) * scaleX - 0.5;
      final tMin = (center - halfX).ceil();
      final tMax = (center + halfX).floor();
      var acc = 0.0;
      var weightSum = 0.0;
      for (var t = tMin; t <= tMax; t++) {
        if (t < 0 || t > srcW - 1) continue;
        final distance = (t - center).abs();
        if (distance >= halfX) continue;
        final weight = 1.0 - distance / halfX;
        acc += src[y * srcW + t] * weight;
        weightSum += weight;
      }
      mid[y * dstW + x] = weightSum > 0.0 ? acc / weightSum : 0.0;
    }
  }
  final scaleY = srcH / dstH;
  final halfY = math.max(1.0, scaleY);
  final out = List<int>.filled(dstW * dstH, 0);
  for (var y = 0; y < dstH; y++) {
    final center = (y + 0.5) * scaleY - 0.5;
    final tMin = (center - halfY).ceil();
    final tMax = (center + halfY).floor();
    for (var x = 0; x < dstW; x++) {
      var acc = 0.0;
      var weightSum = 0.0;
      for (var t = tMin; t <= tMax; t++) {
        if (t < 0 || t > srcH - 1) continue;
        final distance = (t - center).abs();
        if (distance >= halfY) continue;
        final weight = 1.0 - distance / halfY;
        acc += mid[t * dstW + x] * weight;
        weightSum += weight;
      }
      final value = weightSum > 0.0 ? acc / weightSum : 0.0;
      out[y * dstW + x] = (value + 0.5).floor().clamp(0, 255);
    }
  }
  return out;
}

/// Superpone el mapa de atención sobre la imagen original y devuelve PNG.
///
/// Réplica de `heatmap.py::overlay_png` con `mode=center_crop`:
/// 1. Lienzo del tamaño escalado, en negro, con el mapa (ya a `heatSize`)
///    pegado en el offset del recorte central.
/// 2. El lienzo se lleva al tamaño original con el BILINEAR de PIL.
/// 3. `mask = clip(full/255)^0.65`; color = jet(mask); alpha = 0.58*mask;
///    `blended = base*(1-alpha) + color*alpha`; uint8 con truncado (PIL).
Uint8List buildAttentionOverlayPng({
  required img.Image originalRgb,
  required List<int> heat,
  required int heatSize,
  required CropGeometry geometry,
}) {
  final canvas = List<int>.filled(
    geometry.scaledWidth * geometry.scaledHeight,
    0,
  );
  for (var y = 0; y < heatSize; y++) {
    for (var x = 0; x < heatSize; x++) {
      final targetX = geometry.left + x;
      final targetY = geometry.top + y;
      if (targetX < 0 ||
          targetX >= geometry.scaledWidth ||
          targetY < 0 ||
          targetY >= geometry.scaledHeight) {
        continue;
      }
      canvas[targetY * geometry.scaledWidth + targetX] =
          heat[y * heatSize + x].clamp(0, 255);
    }
  }
  final full = resizeBilinearPilGray(
    canvas,
    geometry.scaledWidth,
    geometry.scaledHeight,
    originalRgb.width,
    originalRgb.height,
  );
  final overlay =
      img.Image(width: originalRgb.width, height: originalRgb.height);
  for (final pixel in overlay) {
    final basePixel = originalRgb.getPixel(pixel.x, pixel.y);
    final mask =
        (full[pixel.y * originalRgb.width + pixel.x] / 255.0).clamp(0.0, 1.0);
    final gamma = math.pow(mask, 0.65).toDouble();
    final color = jetColor(gamma);
    final alpha = 0.58 * gamma;
    final red = (basePixel.r / 255.0) * (1.0 - alpha) + color.r * alpha;
    final green = (basePixel.g / 255.0) * (1.0 - alpha) + color.g * alpha;
    final blue = (basePixel.b / 255.0) * (1.0 - alpha) + color.b * alpha;
    pixel.set(
      img.ColorRgb8(
        (red.clamp(0.0, 1.0) * 255.0).truncate().clamp(0, 255),
        (green.clamp(0.0, 1.0) * 255.0).truncate().clamp(0, 255),
        (blue.clamp(0.0, 1.0) * 255.0).truncate().clamp(0, 255),
      ),
    );
  }
  return Uint8List.fromList(img.encodePng(overlay));
}

/// Clasificador local sobre el ONNX embebido (con mapa de atención opcional).
///
/// La correspondencia índice->clase y el nombre del modelo salen del mismo
/// `model_card.json` que usa el backend, para que los reportes locales y
/// remotos citen el mismo artefacto.
class OnnxLocalClassifier implements LocalClassifier {
  OnnxLocalClassifier({
    required List<String> classOrder,
    required this.modelName,
    required this.modelVersion,
    required this.runner,
    this.inputSize = 224,
    Float32List? attentionWeights,
  })  : _classOrder = List.unmodifiable(classOrder),
        attentionWeights = attentionWeights == null
            ? null
            : Float32List.fromList(attentionWeights);

  final List<String> _classOrder;
  final int inputSize;
  final ClassificationTensorRunner runner;
  final String modelName;
  final String modelVersion;

  /// Pesos de la capa lineal final, fila por clase `[clases x canales]`,
  /// exportados por `export_cam_mobile_artifacts.py`. Null = clasificar
  /// sin mapa (igual que el backend sin explicador).
  final Float32List? attentionWeights;

  @override
  Future<LocalEstimate?> classify(Uint8List imageBytes) async {
    final preprocess = preprocessClassification(imageBytes, size: inputSize);
    final output = await runner(preprocess.tensor, inputSize);
    final scores = output.scores;
    if (scores.length != _classOrder.length) return null;
    var best = 0;
    final mapped = <String, double>{};
    for (var i = 0; i < scores.length; i++) {
      final value = scores[i].toDouble();
      mapped[_classOrder[i]] = value;
      if (value > scores[best]) best = i;
    }
    final attention = _renderAttention(
      preprocess: preprocess,
      activations: output.activations,
      classIndex: best,
    );
    return LocalEstimate(
      category: _classOrder[best],
      probability: mapped[_classOrder[best]]!,
      scores: mapped,
      modelName: modelName,
      modelVersion: modelVersion,
      createdAt: DateTime.now(),
      attentionPng: attention,
    );
  }

  /// CAM + overlay; null si no hay pesos/activaciones o el mapa queda vacío
  /// (el backend también guarda el análisis sin mapa en ese caso).
  Uint8List? _renderAttention({
    required ClassificationPreprocess preprocess,
    required Float32List? activations,
    required int classIndex,
  }) {
    final weights = attentionWeights;
    if (weights == null || activations == null || activations.isEmpty) {
      return null;
    }
    final classes = _classOrder.length;
    final channels = weights.length ~/ classes;
    if (classes * channels != weights.length || channels == 0) return null;
    final area = activations.length ~/ channels;
    final side = math.sqrt(area).round();
    if (side * side != area) return null;

    final cam = camFromActivations(
      weights: weights,
      classIndex: classIndex,
      channels: channels,
      activations: activations,
      area: area,
    );
    final sorted = cam.toList()..sort();
    final maximum = sorted.isEmpty ? 0.0 : sorted.last;
    if (!maximum.isFinite || maximum <= 0.0) return null;
    // Referencia robusta: un único pico no debe aplastar el resto (cam.py).
    final reference = math.max(percentile(sorted, 0.99), maximum * 0.4);
    final camHeat = List<int>.generate(
      area,
      (i) => ((cam[i] / reference).clamp(0.0, 1.0) * 255.0)
          .truncate()
          .clamp(0, 255),
    );
    // 7x7 -> inputSize con el BILINEAR de PIL (paridad con cam.py).
    final scaledHeat = resizeBilinearPilGray(
      camHeat,
      side,
      side,
      inputSize,
      inputSize,
    );
    return buildAttentionOverlayPng(
      originalRgb: preprocess.originalRgb,
      heat: scaledHeat,
      heatSize: inputSize,
      geometry: preprocess.geometry,
    );
  }
}

/// Crea la sesión ONNX la primera vez que se clasifica (memoizada), no al
/// arrancar la app. La entrada se llama `images` y mide [1, 3, size, size].
///
/// Con `best_cam.onnx` el grafo declara dos salidas: `probs` y las
/// activaciones de la última conv. La de puntuaciones se identifica por su
/// longitud (la cuenta el model card), no por el orden del mapa.
class OrtAssetTensorRunner {
  OrtAssetTensorRunner({
    required this.modelAsset,
    required this.scoreCount,
    this.inputName = 'images',
  });

  final String modelAsset;
  final int scoreCount;
  final String inputName;
  Future<OrtSession>? _session;

  Future<OrtSession> _load() =>
      _session ??= OnnxRuntime().createSessionFromAsset(modelAsset);

  Future<LocalModelOutput> call(Float32List tensor, int inputSize) async {
    final session = await _load();
    final input = await OrtValue.fromList(
      tensor,
      [1, 3, inputSize, inputSize],
    );
    final outputs = await session.run({inputName: input});
    if (outputs.isEmpty) {
      throw StateError('El modelo local no produjo salidas.');
    }
    var scores = const <double>[];
    Float32List? activations;
    for (final value in outputs.values) {
      final flat = flattenDoubles(await value.asList());
      if (flat.length == scoreCount && scores.isEmpty) {
        scores = flat;
      } else if (flat.length > 1 && activations == null) {
        activations = Float32List.fromList(flat);
      }
    }
    if (scores.isEmpty) {
      throw StateError('El modelo local no devolvió las puntuaciones.');
    }
    return LocalModelOutput(scores, activations: activations);
  }
}

/// Aplana la salida tal como la entrega el runtime: `[p0..p3]`,
/// `[[p0..p3]]` o listas anidadas equivalentes.
List<double> flattenDoubles(dynamic value) {
  final result = <double>[];
  void walk(dynamic node) {
    if (node is List) {
      for (final child in node) {
        walk(child);
      }
    } else if (node is num) {
      result.add(node.toDouble());
    } else {
      throw StateError('Salida del modelo con tipo inesperado.');
    }
  }

  walk(value);
  return result;
}

/// Carga el clasificador local desde los assets `assets/models/`.
///
/// Devuelve null (sin lanzar) si el bundle no está disponible: la app debe
/// arrancar igual aunque falte el modelo local. Si faltan los pesos del CAM,
/// clasifica igual, solo que sin mapa de atención.
Future<OnnxLocalClassifier?> loadLocalClassifierFromAssets({
  String modelAsset = 'assets/models/best_cam.onnx',
  String modelCardAsset = 'assets/models/model_card.json',
  String weightsAsset = 'assets/models/cam_weights.bin',
}) async {
  try {
    final card = jsonDecode(await rootBundle.loadString(modelCardAsset))
        as Map<String, dynamic>;
    final classes = (card['classes'] as List).cast<String>();
    if (classes.isEmpty) return null;
    Float32List? weights;
    try {
      final raw = await rootBundle.load(weightsAsset);
      weights = Float32List.view(
        raw.buffer,
        raw.offsetInBytes,
        raw.lengthInBytes ~/ 4,
      );
      if (weights.isEmpty || weights.length % classes.length != 0) {
        weights = null;
      }
    } catch (_) {
      weights = null;
    }
    return OnnxLocalClassifier(
      classOrder: classes,
      modelName: card['name'] as String? ?? 'onnx-local',
      modelVersion: card['version'] as String? ?? 'local',
      runner: OrtAssetTensorRunner(
        modelAsset: modelAsset,
        scoreCount: classes.length,
      ).call,
      attentionWeights: weights,
    );
  } catch (_) {
    return null;
  }
}
