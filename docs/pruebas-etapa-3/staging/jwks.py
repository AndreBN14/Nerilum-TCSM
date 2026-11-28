"""Claves y tokens ES256 para el staging local (nunca para producción)."""

from __future__ import annotations

import base64
import json
import os
import time
from pathlib import Path
from uuid import UUID

import jwt
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec

DEFAULT_ISSUER = "http://127.0.0.1:9100/auth/v1"
DEFAULT_AUDIENCE = "authenticated"
DEFAULT_KID = "stage-kid"


def state_dir() -> Path:
    configured = os.environ.get("STAGE_STATE_DIR")
    path = Path(configured) if configured else Path(os.environ.get("TEMP", ".")) / "nerilum-stage"
    path.mkdir(parents=True, exist_ok=True)
    return path


def key_path() -> Path:
    return Path(os.environ.get("STAGE_KEY_FILE", state_dir() / "jwks-key.pem"))


def load_or_create_key():
    path = key_path()
    if path.exists():
        return serialization.load_pem_private_key(path.read_bytes(), password=None)
    key = ec.generate_private_key(ec.SECP256R1())
    path.write_bytes(
        key.private_bytes(
            encoding=serialization.Encoding.PEM,
            format=serialization.PrivateFormat.PKCS8,
            encryption_algorithm=serialization.NoEncryption(),
        )
    )
    return key


def _b64(value: int) -> str:
    return base64.urlsafe_b64encode(value.to_bytes(32, "big")).rstrip(b"=").decode()


def public_jwk(key, kid: str = DEFAULT_KID) -> dict[str, str]:
    numbers = key.public_key().public_numbers()
    return {
        "kty": "EC",
        "crv": "P-256",
        "x": _b64(numbers.x),
        "y": _b64(numbers.y),
        "kid": kid,
        "use": "sig",
        "alg": "ES256",
    }


def jwks_document(key, kid: str = DEFAULT_KID) -> dict[str, list[dict[str, str]]]:
    return {"keys": [public_jwk(key, kid)]}


def sign_token(
    key,
    sub: str,
    *,
    kid: str = DEFAULT_KID,
    issuer: str | None = None,
    audience: str = DEFAULT_AUDIENCE,
    expires_in: int = 3600,
    email: str | None = "stage@example.test",
) -> str:
    now = int(time.time())
    payload: dict[str, object] = {
        "iss": issuer or os.environ.get("STAGE_ISSUER", DEFAULT_ISSUER),
        "aud": audience,
        "sub": str(UUID(sub)),
        "iat": now,
        "exp": now + expires_in,
    }
    if email is not None:
        payload["email"] = email
    return jwt.encode(payload, key, algorithm="ES256", headers={"kid": kid, "alg": "ES256"})


def write_token(path: Path, token: str) -> None:
    path.write_text(token, encoding="utf-8")
