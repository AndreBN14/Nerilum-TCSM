# -*- coding: utf-8 -*-
"""Exporta los artefactos moviles del mapa de atencion (CAM).

La app Android no puede hacer en runtime la "cirugia" del grafo que hace
`app/services/cam.py` (aniadir las activaciones de la ultima conv como
salida extra), porque eso requiere el paquete `onnx` de Python. Este script
la hace UNA VEZ offline y deposita en `frontend/assets/models/`:

1. ``best_cam.onnx``: el mismo grafo del clasificador (mismos pesos, mismas
   probabilidades) con la salida de activaciones declarada como salida
   adicional. +38 bytes verificados.
2. ``cam_weights.bin``: los pesos de la capa lineal final, orientados
   (clases, caracteristicas) en float32 little-endian, fila por clase.
   El movil los carga desde el asset porque onnxruntime no expone
   inicializadores desde Dart.

Reutiliza `feature_tensor` y `classification_weights` de cam.py (las mismas
funciones de produccion). El ``best.onnx`` original queda intacto.

Uso (desde back/, con el .venv del proyecto):

    python -m scripts.export_cam_mobile_artifacts
"""

from __future__ import annotations

import logging
import struct
from pathlib import Path

import numpy as np
import onnx
import onnxruntime as ort

from app.services.cam import _orient_weights, classification_weights, feature_tensor

logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")
log = logging.getLogger("export_cam")

BACK_ROOT = Path(__file__).resolve().parents[1]
FRONT_ASSETS = BACK_ROOT.parent / "frontend" / "assets" / "models"


def main() -> int:
    source = BACK_ROOT / "app" / "models" / "best.onnx"
    if not source.is_file():
        log.error("No existe %s", source)
        return 2

    FRONT_ASSETS.mkdir(parents=True, exist_ok=True)

    model = onnx.load(str(source))
    feature = feature_tensor(model.graph)
    raw_weights = classification_weights(model.graph)
    outputs = [output.name for output in model.graph.output]
    if feature not in outputs:
        # Solo en el archivo exportado: el artefacto del backend no se toca.
        model.graph.output.append(onnx.ValueInfoProto(name=feature))
    payload = model.SerializeToString()
    del model

    cam_model = FRONT_ASSETS / "best_cam.onnx"
    cam_model.write_bytes(payload)
    log.info("best_cam.onnx -> %s (%d bytes; original %d)",
             cam_model, cam_model.stat().st_size, source.stat().st_size)

    session = ort.InferenceSession(str(cam_model), providers=["CPUExecutionProvider"])
    names = [o.name for o in session.get_outputs()]
    log.info("salidas: %s", names)
    if names[0] != "probs" or feature not in names:
        log.error("El grafo exportado no expone 'probs' + activaciones.")
        return 1

    feature_index = names.index(feature)
    shape = list(session.get_outputs()[feature_index].shape or [])
    if len(shape) != 4 or not all(isinstance(d, int) and d > 0 for d in shape):
        dummy = np.zeros(
            (1, 3, 224, 224), dtype=np.float32
        )
        shape = list(np.asarray(session.run(None, {"images": dummy})[feature_index]).shape)
    channels = int(shape[1])
    log.info("activaciones: %s", shape)

    weights = _orient_weights(raw_weights, channels)
    classes = int(weights.shape[0])
    if classes != 4 or channels != 1280:
        log.error("Forma de pesos inesperada: %s", weights.shape)
        return 1
    if session.get_outputs()[0].shape != [1, 4]:
        log.error("Salida 'probs' inesperada: %s", session.get_outputs()[0].shape)
        return 1

    weights_file = FRONT_ASSETS / "cam_weights.bin"
    # (clases, caracteristicas) float32 little-endian, fila por clase.
    weights_file.write_bytes(
        struct.pack(f"<{weights.size}f", *np.asarray(weights, dtype="<f4").ravel())
    )
    log.info("cam_weights.bin -> %s (%d bytes, forma %s)",
             weights_file, weights_file.stat().st_size, weights.shape)

    # Consistencia: mismas probabilidades con y sin salida extra.
    plain = ort.InferenceSession(str(source), providers=["CPUExecutionProvider"])
    rng = np.random.default_rng(7)
    probe = rng.random((1, 3, 224, 224)).astype(np.float32)
    a = np.asarray(plain.run(None, {"images": probe})[0]).reshape(-1)
    b = np.asarray(session.run(None, {"images": probe})[0]).reshape(-1)
    if not np.allclose(a, b, atol=0.0):
        log.error("Las probabilidades cambiaron tras la exportacion.")
        return 1
    log.info("paridad probs best.onnx vs best_cam.onnx: OK (%s)",
             np.round(b, 4).tolist())
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
