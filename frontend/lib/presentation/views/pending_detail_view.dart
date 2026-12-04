import 'package:flutter/material.dart';

import '../../domain/models/pending_detail.dart';
import '../../core/theme/nerilum_theme.dart';
import '../widgets/brand_backdrop.dart';
import '../widgets/local_estimate_section.dart';
import '../widgets/main_components.dart';
import '../widgets/zoomable_analysis_image.dart';

/// Detalle de un análisis pendiente de subir: mismo lenguaje visual que el
/// detalle del historial, con la diferencia de que este aún vive solo en el
/// dispositivo (imagen cifrada) y no tiene resultado remoto.
///
/// La estimación local es orientativa y no sustituye la previsualización
/// oficial que se ejecuta automáticamente al reconectar.
class PendingDetailView extends StatelessWidget {
  const PendingDetailView({
    super.key,
    required this.detail,
    required this.estimating,
    required this.onBack,
    required this.onDiscard,
  });

  final PendingDetail detail;
  final bool estimating;
  final VoidCallback onBack;
  final VoidCallback onDiscard;

  @override
  Widget build(BuildContext context) {
    final colors = NerilumPalette.of(context);
    final item = detail.item;
    final estimate = detail.estimate;
    final d = item.createdAt;
    String two(int n) => n.toString().padLeft(2, '0');
    final dateStr =
        '${two(d.day)}/${two(d.month)}/${d.year} · ${two(d.hour)}:${two(d.minute)}';
    final name = item.displayName ?? item.filename;

    return Scaffold(
      body: BrandBackdrop(
        child: SafeArea(
          child: MainPageWidth(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 30),
              children: [
                Row(
                  children: [
                    IconButton(
                      tooltip: 'Volver al historial',
                      onPressed: onBack,
                      icon: const Icon(Icons.arrow_back),
                    ),
                    const Expanded(
                      child: Text(
                        'Detalle del pendiente',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const SizedBox(width: 48),
                  ],
                ),
                const SizedBox(height: 20),

                // ── Cabecera: estado + nombre + fecha ────────────────────
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: colors.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: colors.surfaceRaised,
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(color: colors.mint),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              item.status == 'saving'
                                  ? Icons.cloud_upload_outlined
                                  : Icons.cloud_off_outlined,
                              size: 16,
                              // Color de texto estándar: blanco en tema
                              // oscuro, negro en claro (mintDarkText es para
                              // fondos menta y aquí no se distinguía).
                              color: colors.textPrimary,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                item.status == 'saving'
                                    ? 'Guardado en curso · pendiente de confirmar'
                                    : 'Pendiente local · aún no subido',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: colors.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        name,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        dateStr,
                        style: TextStyle(
                          color: colors.textSecondary,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // ── La imagen guardada, ampliable ────────────────────────
                // Mientras no haya estimación con mapa, la imagen grande
                // ocupa su lugar; cuando llega, la sección de estimación
                // muestra original + mapa de atención lado a lado.
                if (estimate?.attentionPng == null) ...[
                  ZoomableAnalysisImage(
                    bytes: detail.imageBytes,
                    label: 'IRM guardada en este dispositivo',
                    zoomName: name,
                    colors: colors,
                    height: 220,
                  ),
                  const SizedBox(height: 12),
                ],

                // ── Qué pasa al reconectar ───────────────────────────────
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: colors.border),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.sync_outlined,
                        color: colors.mintDarkText,
                        size: 20,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          item.status == 'saving'
                              ? 'La app está confirmando el guardado con el '
                                    'servidor. Si no se completa, el pendiente '
                                    'se reintenta solo.'
                              : 'La imagen está cifrada en este dispositivo. '
                                    'Al reconectar la conexión se previsualiza '
                                    'automáticamente y solo se añade al '
                                    'historial cuando tú pulses Guardar.',
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // ── Estimación local (orientativa) ──────────────────────
                if (estimate != null)
                  LocalEstimateSection(
                    estimate: estimate,
                    imageBytes: detail.imageBytes,
                    imageName: name,
                  )
                else if (estimating)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 18),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        SizedBox(width: 12),
                        Text('Calculando estimación local…'),
                      ],
                    ),
                  ),

                const SizedBox(height: 20),

                // ── Descartar ────────────────────────────────────────────
                OutlinedButton.icon(
                  onPressed: onDiscard,
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Descartar pendiente y borrar su imagen'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(54),
                    foregroundColor: colors.error,
                    side: BorderSide(color: colors.error.withValues(alpha: 0.6)),
                  ),
                ),
                const SizedBox(height: 16),
                const AnalysisDisclaimer(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
