"""Límite de solicitudes en memoria, opcional y desactivado por defecto.

La clave es el token Bearer (hash) o, si no hay token, la IP del cliente. Al
estar desactivado por defecto no cambia el comportamiento existente; se activa
con ``RATE_LIMIT_ENABLED=true`` después de validarlo en staging. En una sola
instancia es suficiente; con varias instancias haría falta un almacén compartido.
"""

from __future__ import annotations

import hashlib
import math
import threading
import time
from collections import deque

from starlette.middleware.base import BaseHTTPMiddleware
from starlette.requests import Request
from starlette.responses import Response

from app.core.config import Settings
from app.core.errors import error_response

_EXEMPT_PATHS = {"/api/v1/health"}


class RateLimitMiddleware(BaseHTTPMiddleware):
    def __init__(self, app, *, settings: Settings) -> None:
        super().__init__(app)
        self._limit = settings.rate_limit_requests
        self._window = float(settings.rate_limit_window_seconds)
        self._enabled = settings.rate_limit_enabled
        self._buckets: dict[str, deque[float]] = {}
        self._lock = threading.Lock()
        self._clock = time.monotonic

    def _key(self, request: Request) -> str:
        authorization = request.headers.get("authorization", "")
        if authorization.lower().startswith("bearer "):
            token = authorization[7:].strip()
            if token:
                return "token:" + hashlib.sha256(token.encode("utf-8")).hexdigest()
        forwarded = request.headers.get("x-forwarded-for", "").split(",")[0].strip()
        host = forwarded or (request.client.host if request.client else "unknown")
        return "ip:" + host

    def _check(self, key: str) -> tuple[bool, int, int]:
        now = self._clock()
        with self._lock:
            bucket = self._buckets.setdefault(key, deque())
            while bucket and now - bucket[0] >= self._window:
                bucket.popleft()
            if len(bucket) >= self._limit:
                retry = max(1, math.ceil(self._window - (now - bucket[0])))
                return False, 0, retry
            bucket.append(now)
            remaining = self._limit - len(bucket)
            reset = max(1, math.ceil(self._window - (now - bucket[0])))
            return True, remaining, reset

    async def dispatch(self, request: Request, call_next) -> Response:
        if (
            not self._enabled
            or request.method == "OPTIONS"
            or not request.url.path.startswith("/api/v1")
            or request.url.path in _EXEMPT_PATHS
        ):
            return await call_next(request)

        allowed, remaining, reset = self._check(self._key(request))
        headers = {
            "RateLimit-Limit": str(self._limit),
            "RateLimit-Remaining": str(remaining),
            "RateLimit-Reset": str(reset),
        }
        if not allowed:
            headers["Retry-After"] = str(reset)
            return error_response(
                429,
                "rate_limited",
                "Demasiadas solicitudes. Inténtalo más tarde.",
                headers=headers,
            )

        response = await call_next(request)
        for name, value in headers.items():
            response.headers.setdefault(name, value)
        return response
