"""Datos deterministas para el staging local (A y B, una imagen de A)."""

from __future__ import annotations

import hashlib
import json
import os
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(REPO / "back"))

import psycopg  # noqa: E402

from app.core.categories import Category  # noqa: E402
from app.services.analyses import AnalysisRecord  # noqa: E402
from app.services.analyses_pg import PostgresAnalysisRepository  # noqa: E402
from jwks import state_dir  # noqa: E402
from local_storage import LocalImageStorage  # noqa: E402

A = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
B = "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"
DEFAULT_DSN = (
    "postgresql://postgres:nerilum_stage_local@127.0.0.1:55433/nerilum_stage?connect_timeout=3"
)


def scores_for(category: str, probability: float) -> dict[str, float]:
    other = round((1.0 - probability) / 3.0, 6)
    return {
        item.value: (probability if item.value == category else other)
        for item in Category
    }


def record(index: int, account: str, category: str, probability: float,
           created_at: str, name: str) -> AnalysisRecord:
    return AnalysisRecord(
        id=f"an_{account[0]}{index:012x}",
        account_id=account,
        category=category,
        probability=probability,
        scores=scores_for(category, probability),
        display_name=name,
        model_name="yolov5-cls",
        model_version="v1.0",
        model_dataset="Alzheimer MRI Dataset (Kaggle)",
        created_at=created_at,
        fixed_id=True,
    )


def main() -> None:
    dsn = os.environ.get("STAGE_DATABASE_URL", DEFAULT_DSN)
    image_path = Path(
        os.environ.get("STAGE_IMAGE")
        or Path(os.environ.get("TEMP", ".")) / "opencode" / "MRI_image.jpeg"
    )
    storage_dir = Path(
        os.environ.get("STAGE_STORAGE_DIR")
        or state_dir() / "storage"
    )
    storage = LocalImageStorage(storage_dir)

    with psycopg.connect(dsn, autocommit=True) as conn:
        conn.execute(
            "DELETE FROM analyses WHERE account_id = %s OR account_id = %s", (A, B)
        )
    storage.clear()

    repository = PostgresAnalysisRepository(dsn)
    categories = [item.value for item in Category]
    probabilities = [0.70, 0.55, 0.85, 0.60]
    for index in range(30):
        repository.create(
            record(
                index,
                A,
                categories[index % len(categories)],
                probabilities[index % len(probabilities)],
                f"2026-11-27T10:{index:02d}:00Z",
                f"Ensayo A {index:02d}",
            )
        )
    for index in range(5):
        repository.create(
            record(
                index,
                B,
                categories[index % len(categories)],
                probabilities[index % len(probabilities)],
                f"2026-11-27T11:{index:02d}:00Z",
                f"Ensayo B {index:02d}",
            )
        )

    image_bytes = image_path.read_bytes()
    digest = hashlib.sha256(image_bytes).hexdigest()
    image_record = record(
        100,
        A,
        "NonDemented",
        0.70,
        "2026-11-27T12:00:00Z",
        "Estudio con imagen",
    )
    image_record.image_path = f"{A}/{image_record.id}.jpg"
    image_record.image_sha256 = digest
    image_record.image_mime_type = "image/jpeg"
    storage.put(image_record.image_path, image_bytes, "image/jpeg")
    repository.create(image_record)
    repository.close()

    state = {
        "database_url": dsn,
        "storage_dir": str(storage_dir),
        "image_file": str(image_path),
        "analysis_id_a": image_record.id,
        "analysis_id_b": record(0, B, categories[0], probabilities[0],
                                "2026-11-27T11:00:00Z", "Ensayo B 00").id,
        "base_url": "http://127.0.0.1:8010/api/v1",
    }
    (state_dir() / "state.json").write_text(
        json.dumps(state, indent=2), encoding="utf-8"
    )
    print(json.dumps(state, indent=2))


if __name__ == "__main__":
    main()

