"""Storage local para staging: imita el contrato de SupabaseImageStorage."""

from __future__ import annotations

import os
import shutil
import tempfile
from pathlib import Path

from app.core.errors import ApiException


class LocalImageStorage:
    def __init__(self, root: Path, *, fail_file: Path | None = None) -> None:
        self.root = Path(root).resolve()
        self.root.mkdir(parents=True, exist_ok=True)
        self.fail_file = Path(
            fail_file
            or os.environ.get("STAGE_STORAGE_FAIL_FILE")
            or (Path(os.environ.get("TEMP", ".")) / "nerilum-stage" / "storage.fail")
        )

    def _check_failure(self) -> None:
        if self.fail_file.exists():
            raise ApiException(
                503,
                "storage_unavailable",
                "No se pudo consultar la imagen almacenada.",
            )

    def _target(self, path: str) -> Path:
        target = (self.root / path).resolve()
        if target != self.root and self.root not in target.parents:
            raise ApiException(404, "not_found", "Imagen no encontrada.")
        return target

    def put(self, path: str, content: bytes, mime_type: str) -> None:
        self._check_failure()
        target = self._target(path)
        if target.exists():
            if target.read_bytes() == content:
                return
            raise ApiException(
                409, "idempotency_conflict", "El archivo ya existe con otro contenido."
            )
        target.parent.mkdir(parents=True, exist_ok=True)
        fd, temporary = tempfile.mkstemp(dir=target.parent, suffix=".tmp")
        try:
            with os.fdopen(fd, "wb") as handle:
                handle.write(content)
            os.replace(temporary, target)
        finally:
            if os.path.exists(temporary):
                os.unlink(temporary)

    def get(self, path: str) -> bytes:
        self._check_failure()
        target = self._target(path)
        if not target.is_file():
            raise ApiException(404, "not_found", "Imagen no encontrada.")
        return target.read_bytes()

    def list(self, prefix: str = "") -> list[dict]:
        base = self.root / prefix
        if not base.exists():
            return []
        return [
            {"name": item.name, "id": str(item.relative_to(self.root))}
            for item in base.iterdir()
            if item.is_file()
        ]

    def remove(self, path: str) -> None:
        self._check_failure()
        target = self._target(path)
        if target.exists():
            target.unlink()

    def clear(self) -> None:
        shutil.rmtree(self.root, ignore_errors=True)
        self.root.mkdir(parents=True, exist_ok=True)

    def close(self) -> None:
        return None
