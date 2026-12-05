import '../models/local_estimate.dart';
import '../models/selected_image.dart';
import '../repositories/local_classifier.dart';

/// Caso de uso: estimar la clase de la imagen seleccionada en el dispositivo.
///
/// Solo se invoca cuando la previsualización remota falló por falta de
/// conexión; su resultado nunca sustituye al flujo preview -> save.
class ClassifyLocally {
  const ClassifyLocally(this._classifier);

  final LocalClassifier _classifier;

  Future<LocalEstimate?> call(SelectedImage image) =>
      _classifier.classify(image.bytes);
}
