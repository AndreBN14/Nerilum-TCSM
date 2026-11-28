"""Comprobaciones HTTP de seguridad del staging (sin ZAP activo)."""

from __future__ import annotations

import json
import os
from pathlib import Path

import httpx
import jwt

from jwks import load_or_create_key, sign_token

STATE = Path(os.environ.get("STAGE_STATE_DIR") or Path(os.environ.get("TEMP", ".")) / "nerilum-stage")
A = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"


def main() -> None:
    state = json.loads((STATE / "state.json").read_text(encoding="utf-8"))
    base = state["base_url"]
    root = base.removesuffix("/api/v1")
    token_a = (STATE / "token-a.txt").read_text(encoding="utf-8").strip()
    key = load_or_create_key()
    expired = sign_token(key, A, expires_in=-60)
    wrong_audience = sign_token(key, A, audience="other")
    wrong_issuer = sign_token(key, A, issuer="http://127.0.0.1:9999/auth/v1")
    unknown_kid = sign_token(key, A, kid="unknown-kid")
    tampered = token_a[:-1] + ("A" if token_a[-1] != "A" else "B")
    result: dict[str, object] = {}

    with httpx.Client(base_url=base, timeout=30) as client:
        health = client.get("/health")
        result["health_headers"] = {
            "x-content-type-options": health.headers.get("x-content-type-options"),
            "x-frame-options": health.headers.get("x-frame-options"),
            "referrer-policy": health.headers.get("referrer-policy"),
            "cache-control": health.headers.get("cache-control"),
            "hsts_http": health.headers.get("strict-transport-security"),
        }
        https = client.get("/health", headers={"X-Forwarded-Proto": "https"})
        result["hsts_forwarded_https"] = https.headers.get("strict-transport-security")

        docs = client.get(f"{root}/docs")
        result["docs"] = {
            "status": docs.status_code,
            "csp": bool(docs.headers.get("content-security-policy")),
            "cache_control": docs.headers.get("cache-control"),
        }
        openapi = client.get(f"{root}/openapi.json")
        result["openapi_status"] = openapi.status_code

        missing = client.get("/analyses")
        result["missing_token"] = {
            "status": missing.status_code,
            "cache_control": missing.headers.get("cache-control"),
            "x_content_type_options": missing.headers.get("x-content-type-options"),
        }

        cases = {
            "tampered": tampered,
            "expired": expired,
            "wrong_audience": wrong_audience,
            "wrong_issuer": wrong_issuer,
            "unknown_kid": unknown_kid,
        }
        result["invalid_tokens"] = {
            name: client.get(
                "/analyses", headers={"Authorization": f"Bearer {value}"}
            ).status_code
            for name, value in cases.items()
        }

        valid = client.get(
            "/analyses", headers={"Authorization": f"Bearer {token_a}"}
        )
        result["valid_token_status"] = valid.status_code
        result["valid_token_cache"] = valid.headers.get("cache-control")

        invalid_image = client.post(
            "/analyses/preview",
            headers={"Authorization": f"Bearer {token_a}"},
            files={"file": ("not-image.txt", b"no es una imagen", "text/plain")},
        )
        result["invalid_image"] = {
            "status": invalid_image.status_code,
            "code": invalid_image.json().get("code"),
        }

        cors_allowed = client.options(
            "/analyses",
            headers={
                "Origin": "http://127.0.0.1:3000",
                "Access-Control-Request-Method": "GET",
            },
        )
        cors_denied = client.options(
            "/analyses",
            headers={
                "Origin": "https://evil.example",
                "Access-Control-Request-Method": "GET",
            },
        )
        result["cors"] = {
            "allowed": cors_allowed.status_code,
            "denied": cors_denied.status_code,
        }

    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
