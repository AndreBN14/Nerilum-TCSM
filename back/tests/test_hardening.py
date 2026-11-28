"""Cabeceras de seguridad, docs, caché, rate limit y PostgreSQL no disponible."""

from __future__ import annotations

import psycopg
from fastapi.testclient import TestClient

from app.core.config import Settings
from app.main import create_app
from conftest import build_app, build_verifier, sign_token


def _public_app(tmp_path):
    return create_app(
        Settings(_env_file=None, model_dir=None, database_path=tmp_path / "hardening.db")
    )


def test_security_headers_are_present(tmp_path):
    with TestClient(_public_app(tmp_path)) as client:
        response = client.get("/api/v1/health")
    assert response.headers["x-content-type-options"] == "nosniff"
    assert response.headers["x-frame-options"] == "DENY"
    assert response.headers["referrer-policy"] == "no-referrer"
    assert response.headers["cache-control"] == "no-store"


def test_hsts_only_over_https(tmp_path):
    with TestClient(_public_app(tmp_path), base_url="https://testserver") as client:
        secure = client.get("/api/v1/health")
    assert secure.headers["strict-transport-security"] == "max-age=31536000"

    with TestClient(_public_app(tmp_path)) as client:
        plain = client.get("/api/v1/health")
    assert "strict-transport-security" not in plain.headers


def test_docs_are_disabled_in_production_by_default(tmp_path):
    app = create_app(
        Settings(
            _env_file=None,
            app_env="production",
            model_dir=None,
            database_path=tmp_path / "prod.db",
        )
    )
    with TestClient(app) as client:
        assert client.get("/docs").status_code == 404
        assert client.get("/openapi.json").status_code == 404


def test_docs_can_be_forced_in_production(tmp_path):
    app = create_app(
        Settings(
            _env_file=None,
            app_env="production",
            docs_enabled=True,
            model_dir=None,
            database_path=tmp_path / "prod-docs.db",
        )
    )
    with TestClient(app) as client:
        docs = client.get("/docs")
        schema = client.get("/openapi.json")
    assert docs.status_code == 200
    assert schema.status_code == 200
    assert docs.headers["cache-control"] == "no-store"
    assert "content-security-policy" in docs.headers


def test_docs_have_csp_and_no_store(tmp_path):
    with TestClient(_public_app(tmp_path)) as client:
        response = client.get("/docs")
    assert response.headers["cache-control"] == "no-store"
    assert "frame-ancestors 'none'" in response.headers["content-security-policy"]


def test_sensitive_routes_are_private_and_not_stored(stub, keypair):
    token = sign_token(keypair)
    app = build_app(build_verifier(stub))
    with TestClient(app) as client:
        anonymous = client.get("/api/v1/analyses")
        authenticated = client.get(
            "/api/v1/analyses", headers={"Authorization": f"Bearer {token}"}
        )
    assert anonymous.status_code == 401
    assert anonymous.headers["cache-control"] == "private, no-store"
    assert authenticated.status_code == 200
    assert authenticated.headers["cache-control"] == "private, no-store"


def test_rate_limit_returns_429_with_retry_after(stub, keypair):
    token = sign_token(keypair)
    app = build_app(
        build_verifier(stub),
        settings_overrides={
            "rate_limit_enabled": True,
            "rate_limit_requests": 2,
            "rate_limit_window_seconds": 60,
        },
    )
    headers = {"Authorization": f"Bearer {token}"}
    with TestClient(app) as client:
        first = client.get("/api/v1/auth/me", headers=headers)
        second = client.get("/api/v1/auth/me", headers=headers)
        third = client.get("/api/v1/auth/me", headers=headers)
    assert first.status_code == 200
    assert second.status_code == 200
    assert third.status_code == 429
    assert third.json()["error"]["code"] == "rate_limited"
    assert third.headers["retry-after"] == "60"
    assert third.headers["ratelimit-remaining"] == "0"


def test_rate_limit_is_per_token(stub, keypair):
    first_token = sign_token(keypair)
    second_token = sign_token(keypair, sub="22222222-2222-2222-2222-222222222222")
    app = build_app(
        build_verifier(stub),
        settings_overrides={
            "rate_limit_enabled": True,
            "rate_limit_requests": 1,
            "rate_limit_window_seconds": 60,
        },
    )
    with TestClient(app) as client:
        first = client.get(
            "/api/v1/auth/me",
            headers={"Authorization": f"Bearer {first_token}"},
        )
        second = client.get(
            "/api/v1/auth/me",
            headers={"Authorization": f"Bearer {second_token}"},
        )
    assert first.status_code == 200
    assert second.status_code == 200


def test_health_is_exempt_from_rate_limit(stub):
    app = build_app(
        build_verifier(stub),
        settings_overrides={
            "rate_limit_enabled": True,
            "rate_limit_requests": 1,
            "rate_limit_window_seconds": 60,
        },
    )
    with TestClient(app) as client:
        responses = [client.get("/api/v1/health") for _ in range(3)]
    assert all(response.status_code == 200 for response in responses)


def test_postgres_operational_error_maps_to_503(stub, keypair):
    token = sign_token(keypair)
    app = build_app(build_verifier(stub))

    def unavailable(*args, **kwargs):
        raise psycopg.OperationalError("db down")

    with TestClient(app) as client:
        app.state.services.analyses.list_by_account = unavailable
        response = client.get(
            "/api/v1/analyses", headers={"Authorization": f"Bearer {token}"}
        )
    assert response.status_code == 503
    assert response.json()["error"]["code"] == "service_unavailable"
    assert response.headers["retry-after"] == "5"
    assert "db down" not in response.text
    assert "Traceback" not in response.text
