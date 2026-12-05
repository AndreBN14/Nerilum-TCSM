import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'package:frontend/app/app_dependencies.dart';
import 'package:frontend/domain/models/analysis_preview.dart';
import 'package:frontend/domain/models/analysis_result.dart';
import 'package:frontend/domain/models/local_estimate.dart';
import 'package:frontend/domain/models/pending_analysis.dart';
import 'package:frontend/domain/models/selected_image.dart';
import 'package:frontend/domain/repositories/local_classifier.dart';
import 'package:frontend/domain/repositories/pending_analysis_repository.dart';

/// Repositorio de pendientes falso: registra descartes y deja consultar la
/// lista para verificar que la cola quedó actualizada.
class _PendingRepo implements PendingAnalysisRepository {
  final items = <PendingAnalysis>[];
  final discarded = <String>[];

  @override
  Future<PendingAnalysis> enqueue(String ownerId, SelectedImage image) async {
    throw UnimplementedError();
  }

  @override
  Future<List<PendingAnalysis>> list(String ownerId) async =>
      List<PendingAnalysis>.of(items);

  @override
  Future<PendingAnalysis?> find(String ownerId, String id) async {
    for (final item in items) {
      if (item.id == id) return item;
    }
    return null;
  }

  @override
  Future<SelectedImage> image(String ownerId, String id) async => SelectedImage(
        name: 'mri.png',
        extension: 'png',
        bytes: Uint8List.fromList([1, 2, 3]),
      );

  @override
  Future<void> discard(String ownerId, String id) async {
    discarded.add(id);
    items.removeWhere((item) => item.id == id);
  }

  @override
  Future<void> resetPreview(String ownerId, String id) async {}

  @override
  Future<void> releaseExpiredSave(String ownerId, String id) async {}

  @override
  Future<void> beginSave(
    String ownerId,
    String id, {
    required String previewId,
    required String proof,
    required DateTime expiresAt,
    required String name,
  }) async {}

  @override
  Future<void> complete(String ownerId, String id) async {}
}

/// Clasificador local falso: devuelve una estimación fija.
class _Classifier implements LocalClassifier {
  @override
  Future<LocalEstimate?> classify(Uint8List imageBytes) async =>
      LocalEstimate(
        category: 'VeryMildDemented',
        probability: 0.7,
        scores: const {
          'NonDemented': 0.1,
          'VeryMildDemented': 0.7,
          'MildDemented': 0.15,
          'ModerateDemented': 0.05,
        },
        modelName: 'test',
        modelVersion: 'v0',
        createdAt: DateTime.utc(2026, 12, 4),
      );
}

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  Future<(AppDependencies, _PendingRepo)> buildHarness(
      {LocalClassifier? classifier,}) async {
    final repo = _PendingRepo();
    repo.items.add(
      PendingAnalysis(
        id: 'p1',
        ownerId: 'owner',
        filename: 'mri.png',
        extension: 'png',
        status: 'pending',
        createdAt: DateTime.utc(2026, 12, 4),
      ),
    );
    final deps = AppDependencies(
      pendingAnalyses: repo,
      localClassifier: classifier,
    );
    final auth = deps.createAuthViewModel();
    await auth.login('demo@nerilum.app', 'Demo1234');
    auth.dispose();
    return (deps, repo);
  }

  AnalysisPreview buildPreview() => AnalysisPreview(
        result: AnalysisResult(
          id: 'an_test',
          category: 'NonDemented',
          probability: .8,
          scores: const {
            'NonDemented': .8,
            'VeryMildDemented': .1,
            'MildDemented': .06,
            'ModerateDemented': .04,
          },
          createdAt: DateTime.utc(2026, 12, 4),
        ),
        saveProof: 'proof',
        expiresAt: DateTime.utc(2026, 12, 4, 1),
      );

  test('«Descartar resultado» elimina también el pendiente que lo originó',
      () async {
    final (deps, repo) = await buildHarness();
    addTearDown(deps.dispose);
    final model = deps.mainViewModel;

    // Estado tal como lo deja previewPending al abrir un pendiente.
    model.image = SelectedImage(
      name: 'mri.png',
      extension: 'png',
      bytes: Uint8List.fromList([1, 2, 3]),
    );
    model.preview = buildPreview();
    model.activePendingId = 'p1';
    await model.loadPending();

    await model.discardPreviewWithPending();

    expect(model.preview, isNull);
    expect(model.activePendingId, isNull);
    expect(repo.discarded, ['p1']);
    expect(model.pendingAnalyses, isEmpty);
  });

  test('La imagen pendiente se puede abrir sin conexión (lectura local)',
      () async {
    final (deps, repo) = await buildHarness();
    addTearDown(deps.dispose);
    final model = deps.mainViewModel;
    await model.loadPending();

    final bytes = await model.pendingImageBytes('p1');

    expect(bytes, isNotNull);
    expect(bytes, isNotEmpty);
    // La lectura no descarta ni altera la cola.
    expect(repo.discarded, isEmpty);
    expect(model.pendingAnalyses.map((item) => item.id), contains('p1'));
  });

  test('El detalle del pendiente abre sin conexión y calcula la estimación',
      () async {
    final (deps, repo) = await buildHarness(classifier: _Classifier());
    addTearDown(deps.dispose);
    final model = deps.mainViewModel;
    await model.loadPending();

    final opened = await model.openPendingDetail('p1');

    expect(opened, isTrue);
    expect(model.pendingDetail, isNotNull);
    expect(model.pendingDetail!.imageBytes, isNotEmpty);
    expect(model.pendingDetail!.item.id, 'p1');
    expect(model.pendingDetail!.estimate, isNotNull);
    expect(model.pendingDetail!.estimate!.category, 'VeryMildDemented');
    expect(model.pendingDetailEstimating, isFalse);
    // Abrir el detalle no altera la cola.
    expect(repo.discarded, isEmpty);
    expect(model.pendingAnalyses.map((item) => item.id), contains('p1'));
  });

  test('Descartar desde el detalle borra el pendiente y cierra', () async {
    final (deps, repo) = await buildHarness();
    addTearDown(deps.dispose);
    final model = deps.mainViewModel;
    final opened = await model.openPendingDetail('p1');
    expect(opened, isTrue);

    await model.discardPendingFromDetail();

    expect(model.pendingDetail, isNull);
    expect(repo.discarded, ['p1']);
    expect(model.pendingAnalyses, isEmpty);
  });

  test('La salida sin guardar conserva el pendiente en la cola', () async {
    final (deps, repo) = await buildHarness();
    addTearDown(deps.dispose);
    final model = deps.mainViewModel;

    model.preview = buildPreview();
    model.activePendingId = 'p1';
    await model.loadPending();

    // Ruta del diálogo «Salir sin guardar» (contrato del Paso 3).
    model.discardPreview();

    expect(model.preview, isNull);
    expect(repo.discarded, isEmpty);
    expect(model.pendingAnalyses.map((item) => item.id), contains('p1'));
  });
}
