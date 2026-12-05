import 'package:flutter/foundation.dart';

import 'local_estimate.dart';
import 'pending_analysis.dart';

/// Detalle local de un pendiente: la imagen ya desencriptada y, si el modelo
/// embebido está disponible, su estimación local orientativa.
///
/// No contiene ningún dato remoto: el análisis oficial nace de la
/// previsualización del backend al reconectar.
@immutable
class PendingDetail {
  const PendingDetail({
    required this.item,
    required this.imageBytes,
    this.estimate,
  });

  final PendingAnalysis item;
  final Uint8List imageBytes;
  final LocalEstimate? estimate;

  PendingDetail withEstimate(LocalEstimate? value) => PendingDetail(
        item: item,
        imageBytes: imageBytes,
        estimate: value,
      );
}
