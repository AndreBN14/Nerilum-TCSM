import 'package:flutter/foundation.dart';

import '../models/local_estimate.dart';

/// Puerto de clasificación local (offline) sobre los bytes de una imagen.
///
/// Devuelve null cuando el modelo local no está disponible en la plataforma
/// o no pudo inicializarse: la app debe seguir funcionando sin estimación.
abstract class LocalClassifier {
  Future<LocalEstimate?> classify(Uint8List imageBytes);
}
