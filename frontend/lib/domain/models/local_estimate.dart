import 'package:flutter/foundation.dart';

/// Estimación de clasificación calculada EN EL DISPOSITIVO, sin conexión.
///
/// No es una previsualización oficial: no lleva comprobante firmado
/// (`save_proof`) y por eso no puede guardarse en el historial. Sirve solo
/// como orientación cuando no hay red; el análisis que se guarda siempre
/// nace de `POST /analyses/preview` en el backend.
@immutable
class LocalEstimate {
  const LocalEstimate({
    required this.category,
    required this.probability,
    required this.scores,
    required this.modelName,
    required this.modelVersion,
    required this.createdAt,
    this.attentionPng,
  });

  /// Etiqueta con mayor probabilidad (p. ej. `VeryMildDemented`).
  final String category;

  /// Probabilidad de la categoría estimada, entre 0 y 1.
  final double probability;

  /// Puntuación por clase, tal como sale del modelo local (softmax integrado).
  final Map<String, double> scores;

  /// Nombre del artefacto ONNX embebido (del model card incluido).
  final String modelName;

  /// Versión del artefacto local.
  final String modelVersion;

  /// Momento de la estimación local.
  final DateTime createdAt;

  /// Mapa de atención (CAM) superpuesto sobre la IRM original, en PNG.
  /// Null cuando no hay pesos/activaciones o el mapa quedó vacío: la
  /// estimación sigue siendo válida, igual que el análisis sin mapa.
  final Uint8List? attentionPng;

  /// Mismo aviso de alcance que emite el backend.
  static const String disclaimer =
      'Resultado orientativo. No constituye un diagnóstico médico.';
}
