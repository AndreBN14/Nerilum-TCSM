# Inferencia local (offline) en Android

Clasificación de la imagen MRI **en el dispositivo** cuando no hay conexión,
usando el mismo artefacto ONNX del backend (`assets/models/best.onnx`,
4,9 MB) con `flutter_onnxruntime`. Es una **estimación orientativa**: no
sustituye al flujo oficial `preview -> save`.

## Por qué es solo orientativa

El guardado en el historial exige un comprobante firmado (`save_proof`,
HMAC del servidor). Un resultado calculado en el móvil no puede generar
ese comprobante y el backend nunca confía en el cliente, así que la
estimación local:

- no se guarda en el historial ni crea fila remota;
- se muestra en un panel propio («Estimación local (sin conexión)») con
  categoría, distribución y el mismo aviso de alcance del backend;
- convive con la cola existente: el usuario puede seguir guardando la
  imagen como **pendiente** para previsualizar y decidir al reconectar.

## Receta de inferencia (paridad con el backend)

Replica `back/app/services/inference.py` (`center_crop`, verificado contra
el grafo real del `.onnx`):

1. Decodificar y convertir a RGB.
2. Escalar el lado corto a 224 (bilinear, proporción intacta).
3. Recorte central 224x224.
4. float32 en [0, 1], NCHW, entrada `images` [1, 3, 224, 224].
5. La salida `probs` [1, 4] **ya trae el softmax integrado**: no se
   re-aplica.
6. Índices -> clases según `assets/models/model_card.json` (la misma
   tarjeta del backend: MildDemented, ModerateDemented, NonDemented,
   VeryMildDemented).

Diferencia esperada frente al backend: el bilinear de `package:image` no es
bit-idéntico al de PIL (convención de medio píxel), por lo que las
puntuaciones pueden variar ~±0.02 sin cambiar la categoría dominante.

## Integración

| Pieza | Dónde |
| --- | --- |
| Modelo + tarjeta | `assets/models/` (copia de `back/app/models/`) |
| Puerto de dominio | `lib/domain/repositories/local_classifier.dart` |
| Caso de uso | `lib/domain/usecases/classify_locally.dart` |
| Modelo de resultado | `lib/domain/models/local_estimate.dart` |
| Implementación ONNX | `lib/data/datasources/onnx_local_classifier.dart` |
| Fallback en `analyze()` | `lib/presentation/viewmodels/main_view_model.dart` |
| Panel UI | `_LocalEstimatePanel` en `lib/presentation/views/analysis_view.dart` |

Activación: solo Android con `AUTH_MODE=supabase` y `API_BASE_URL`
configurada (igual que la cola de pendientes, `lib/main.dart`). La sesión
ONNX se crea en puro diferido: el primer uso paga la carga, no el arranque.

`android/app/proguard-rules.pro` ya incluye `-keep class ai.onnxruntime.**`
(exigido por el plugin). Si Gradle exige un `minSdk` mayor al compilar,
ajústalo en `android/app/build.gradle.kts` según el mensaje del error.

## Mapa de atención (CAM) local

La estimación local incluye, cuando hay pesos y activaciones, el mismo mapa
de atención que produce el backend (`cam.py`): ReLU(W·A) con W=(4,1280)
embebida en el grafo y A=[1,1280,7,7], la misma normalización robusta
(percentil 99 / 40% del máximo), reescalado BILINEAR y el colormap/gamma/
blending de `heatmap.py`. Sin PyTorch y con costo de APK prácticamente nulo:

- `best_cam.onnx` (4.889.558 bytes; +38 respecto a `best.onnx`): el mismo
  grafo del clasificador con las activaciones de la última conv declaradas
  como salida extra. Lo genera `back/scripts/export_cam_mobile_artifacts.py`
  reutilizando las funciones de producción de `cam.py`; el `best.onnx`
  original no se toca y las probabilidades quedan intactas (verificado).
- `cam_weights.bin` (20 KB): W fila por clase, float32 LE; el runtime no
  expone inicializadores desde Dart.

La cirugía del grafo NO puede hacerse en runtime en Dart (requiere el
paquete `onnx` de Python): por eso se exporta una vez offline y el móvil
carga ese artefacto. El reescalado usa `resizeBilinearPilGray`, una réplica
exacta del BILINEAR de PIL (centros de medio píxel, taps descartados en los
bordes y renormalizados): `package:image` mapea extremos y desplazaba el
mapa medio píxel respecto al servidor.

**Paridad medida contra el backend** (misma imagen, mismas activaciones
reales del `best_cam.onnx`, overlay de `cam.py`+`heatmap.py` como referencia):
diferencia media 0,12/255 y máxima 2,7/255 — sub-cuantización. El test
comprometido `overlay de paridad` usa la mini-referencia generada por el
backend (`test/fixtures/cam/overlay_reference.png`).

El panel local muestra el mapa con el mismo criterio de alcance de HU-008:
«no es una localización clínica validada». La presentación replica la vista
de detalle del análisis: IRM original y mapa de atención lado a lado,
ampliables al tocarlos (`ZoomableAnalysisImage`), clase estimada con la
misma tipografía, distribución con el widget `ClassScores` (compartido con
el detalle y la previsualización) y un botón «Guardar en dispositivo» que
encola la imagen cifrada como pendiente. La información del artefacto
(modelo/versión) no se muestra al usuario.

## Cómo se verifica

1. **Unidades (sin Android):** `flutter test test/local_classifier_test.dart`
   cubre la geometría del recorte central, el layout NCHW, el rango [0,1],
   el mapeo índice->clase, la matemática del CAM (ReLU(W·A), percentil,
   jet), la paridad del overlay contra la referencia del backend y bytes
   corruptos.
2. **Paridad de probabilidades con el backend:** desde `back/`,
   `python -m scripts.local_model_parity <imagen>` imprime la geometría y
   las puntuaciones del servidor para esa imagen; compáralas con el panel
   local de la misma imagen (misma categoría dominante, |Δ| < 0.02).
3. **Paridad del mapa:** los artefactos los genera y verifica
   `export_cam_mobile_artifacts.py` (probabilidades idénticas con y sin
   salida extra); el render Dart quedó medido a 0,12/255 de diferencia
   media contra el overlay del backend.
4. **Manual en dispositivo:** modo avión -> Analizar -> aparece el panel
   local con categoría, probabilidades y mapa; «Guardar pendiente» sigue
   disponible; al reconectar, el flujo oficial (preview -> Guardar)
   funciona igual y el panel desaparece al reintentar con conexión.

## Fuera de alcance (por decisión)

- Caché del historial remoto y ventana máxima offline: siguen como está
  planificado en `infraestructura/Plan definitivo v1`.
- El mapa en la pantalla de resultado REMOTO (línea base HU-008 sin cambios)
  y el Grad-CAM con gradientes de `gradcam.py` (vía legado con torch).
