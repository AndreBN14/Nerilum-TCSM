"""Servidor de staging local: ONNX real, PostgreSQL local y storage de archivos."""

from __future__ import annotations

import os
import secrets
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(REPO / "back"))

import httpx  # noqa: E402
import uvicorn  # noqa: E402

from app.core.config import Settings  # noqa: E402
from app.core.security import SupabaseJWTVerifier  # noqa: E402
from app.main import create_app  # noqa: E402
from app.services.analyses_pg import PostgresAnalysisRepository  # noqa: E402
from app.services.container import Services  # noqa: E402
from app.services.inference import InferenceError, OnnxClassifier  # noqa: E402
from jwks import state_dir  # noqa: E402
from local_storage import LocalImageStorage  # noqa: E402

PORT = int(os.environ.get("STAGE_PORT", "8010"))
SUPABASE_URL = os.environ.get("STAGE_SUPABASE_URL", "http://127.0.0.1:9100")
DSN = os.environ.get(
    "STAGE_DATABASE_URL",
    "postgresql://postgres:nerilum_stage_local@127.0.0.1:55433/nerilum_stage?connect_timeout=3",
)


class SwitchableInference:
    """Permite simular un fallo de inferencia con un archivo bandera."""

    def __init__(self, inner: OnnxClassifier, fail_file: Path) -> None:
        self._inner = inner
        self._fail_file = fail_file

    @property
    def ready(self) -> bool:
        return self._inner.ready

    @property
    def model_info(self):
        return self._inner.model_info

    def analyze(self, image):
        if self._fail_file.exists():
            raise InferenceError("Fallo de inferencia inducido.")
        return self._inner.analyze(image)


def build_app():
    state = state_dir()
    settings = Settings(
        _env_file=None,
        app_env="development",
        host="127.0.0.1",
        port=PORT,
        supabase_url=SUPABASE_URL,
        supabase_publishable_key="stage",
        supabase_jwt_audience="authenticated",
        supabase_jwt_issuer=f"{SUPABASE_URL}/auth/v1",
        database_url=DSN,
        database_path=state / "unused.db",
        model_dir=REPO / "back" / "app" / "models",
        model_input_size=224,
        analysis_proof_secret=os.environ.get("STAGE_PROOF_SECRET")
        or secrets.token_hex(32),
        docs_enabled=True,
        cors_origins=["http://127.0.0.1:3000"],
        rate_limit_enabled=os.environ.get("STAGE_RATE_LIMIT_ENABLED", "false").lower()
        == "true",
        rate_limit_requests=int(os.environ.get("STAGE_RATE_LIMIT_REQUESTS", "120")),
        rate_limit_window_seconds=int(
            os.environ.get("STAGE_RATE_LIMIT_WINDOW_SECONDS", "60")
        ),
    )
    inference = SwitchableInference(
        OnnxClassifier(
            settings.model_dir,
            resize_mode=settings.model_resize_mode,
            softmax=settings.model_softmax,
            input_size=settings.model_input_size,
        ),
        state / "inference.fail",
    )
    verifier = SupabaseJWTVerifier(
        settings.supabase_url,
        audience=settings.supabase_jwt_audience,
        issuer=settings.resolved_issuer,
        timeout=5,
        client=httpx.AsyncClient(timeout=5),
    )
    analyses = PostgresAnalysisRepository(settings.database_url)
    storage = LocalImageStorage(
        Path(os.environ.get("STAGE_STORAGE_DIR") or state / "storage")
    )
    services = Services(
        inference=inference,
        token_verifier=verifier,
        analyses=analyses,
        image_storage=storage,
    )
    return create_app(settings, services)


app = build_app()


if __name__ == "__main__":
    uvicorn.run(app, host="127.0.0.1", port=PORT, log_level="warning", access_log=False)

