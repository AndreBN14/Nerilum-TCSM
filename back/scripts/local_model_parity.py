# -*- coding: utf-8 -*-
"""Paridad del modelo local (movil) contra el backend.

Imprime la geometria del preprocesado y las puntuaciones del backend para
una imagen, de modo que puedan compararse con la "Estimacion local" que
muestra la app movil (misma imagen, flujo offline). Criterio de paridad
acordado: misma categoria dominante y diferencia por clase < 0.02 (los
bilineares de PIL y package:image no son bit-identicos).

Uso (desde back/, con el .venv del proyecto):

    python -m scripts.local_model_parity ruta/a/imagen.png
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

from PIL import Image

from app.services.inference import OnnxClassifier, preprocess_classification


def main() -> int:
    if len(sys.argv) != 2:
        print(__doc__)
        return 2
    path = Path(sys.argv[1])
    if not path.is_file():
        print(f"No existe: {path}")
        return 2

    image = Image.open(path)
    # Mismos defaults del backend: center_crop y softmax integrado (False).
    classifier = OnnxClassifier("app/models")
    if not classifier.ready:
        print("El modelo del backend no esta disponible (app/models).")
        return 1

    batch, geometry = preprocess_classification(
        image, resize_mode="center_crop", input_size=224
    )
    scores = classifier.analyze(image)
    best = max(scores.items(), key=lambda kv: kv[1])[0]

    print("imagen:", path)
    print("geometria:", json.dumps(geometry, ensure_ascii=False))
    print("tensor: forma", batch.shape, "| primeros 6 valores:",
          [round(float(v), 4) for v in batch.reshape(-1)[:6]])
    print("puntuaciones backend:")
    for label, score in sorted(scores.items(), key=lambda kv: -kv[1]):
        print(f"  {label:<20} {score:.4f}")
    print("categoria dominante backend:", best)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
