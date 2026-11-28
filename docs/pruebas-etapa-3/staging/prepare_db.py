"""Prepara la base PostgreSQL local del staging aplicando las migraciones."""

from __future__ import annotations

import os
from pathlib import Path

import psycopg

REPO = Path(__file__).resolve().parents[3]
MIGRATIONS = REPO / "back" / "migrations"
DEFAULT_DSN = (
    "postgresql://postgres:nerilum_stage_local@127.0.0.1:55433/nerilum_stage?connect_timeout=3"
)


def main() -> None:
    dsn = os.environ.get("STAGE_DATABASE_URL", DEFAULT_DSN)
    with psycopg.connect(dsn, autocommit=True) as conn:
        for role in ("anon", "authenticated"):
            exists = conn.execute(
                "SELECT 1 FROM pg_roles WHERE rolname = %s", (role,)
            ).fetchone()
            if not exists:
                conn.execute(f"CREATE ROLE {role} NOLOGIN")
        for name in (
            "001_create_analyses.sql",
            "002_secure_existing_analyses.sql",
            "003_align_probability_precision.sql",
            "004_analysis_idempotency.sql",
            "005_analysis_images.sql",
        ):
            conn.execute((MIGRATIONS / name).read_text(encoding="utf-8"))
        columns = conn.execute(
            "SELECT COUNT(*) FROM information_schema.columns "
            "WHERE table_schema = current_schema() AND table_name = 'analyses'"
        ).fetchone()[0]
        print(f"Base preparada: analyses con {columns} columnas")


if __name__ == "__main__":
    main()

