import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/theme/nerilum_theme.dart';
import '../../core/utils/category_label.dart';
import '../../core/utils/score_text.dart';
import '../../domain/models/local_estimate.dart';
import 'class_scores.dart';
import 'main_components.dart';
import 'zoomable_analysis_image.dart';

/// Estimación local (offline) con el mismo lenguaje visual que la vista de
/// detalle del análisis: IRM original y mapa de atención ampliables al
/// tocarlos, clase estimada y distribución por clase.
///
/// No sustituye al flujo oficial: no lleva comprobante firmado y nunca se
/// guarda en el historial. Se usa tanto en la pestaña de análisis (con
/// [onQueue] para encolar) como en el detalle de un pendiente (sin [onQueue]).
class LocalEstimateSection extends StatelessWidget {
  const LocalEstimateSection({
    super.key,
    required this.estimate,
    required this.imageBytes,
    required this.imageName,
    this.onQueue,
  });

  final LocalEstimate estimate;

  /// Bytes de la imagen a la que corresponde la estimación.
  final Uint8List? imageBytes;

  final String? imageName;

  /// Encolar la imagen cifrada como pendiente («Guardar en dispositivo»).
  /// Ausente cuando la imagen ya está encolada (detalle de pendiente).
  final VoidCallback? onQueue;

  @override
  Widget build(BuildContext context) {
    final colors = NerilumPalette.of(context);
    final attention = estimate.attentionPng;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (attention != null) ...[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: colors.mint),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.offline_bolt_outlined,
                      color: colors.mintDarkText,
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Estimación local (sin conexión)',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: ZoomableAnalysisImage(
                        bytes: imageBytes,
                        label: 'IRM original',
                        zoomName: imageName ?? 'Imagen seleccionada',
                        colors: colors,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ZoomableAnalysisImage(
                        bytes: attention,
                        label: 'Mapa de atención',
                        zoomName: 'Mapa de atención',
                        colors: colors,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  'El mapa de atención muestra en qué zonas se fijó más el '
                  'sistema. No identifica lesiones ni sustituye una valoración '
                  'médica.',
                  style: TextStyle(color: colors.textSecondary, fontSize: 11),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: colors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Clase estimada',
                style: TextStyle(color: colors.textSecondary, fontSize: 13),
              ),
              const SizedBox(height: 6),
              Text(
                categoryLabel(estimate.category),
                style: TextStyle(
                  color: colors.mint,
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Puntuación del modelo: ${scoreText(estimate.probability)}',
                style: TextStyle(color: colors.textSecondary, fontSize: 13),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        ClassScores(scores: estimate.scores, category: estimate.category),
        if (onQueue != null) ...[
          const SizedBox(height: 20),
          MintButton(
            label: 'Guardar en dispositivo',
            icon: Icons.save_outlined,
            onPressed: onQueue,
          ),
        ],
        const SizedBox(height: 12),
        Text(
          'No se guarda en el historial: al reconectar, previsualiza el '
          'análisis oficial y decide si guardarlo.',
          style: TextStyle(color: colors.textSecondary, fontSize: 12),
        ),
        const SizedBox(height: 6),
        Text(
          LocalEstimate.disclaimer,
          style: TextStyle(color: colors.textSecondary, fontSize: 12),
        ),
      ],
    );
  }
}
