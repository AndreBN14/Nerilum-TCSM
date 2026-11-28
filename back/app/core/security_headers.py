"""Cabeceras de seguridad y política de caché de las respuestas HTTP.

Se aplican a todas las respuestas, incluidas las generadas por errores y por
CORS. La documentación interactiva recibe además una CSP compatible con
Swagger UI/ReDoc; las respuestas con datos de cuenta nunca se cachean.
"""

from __future__ import annotations

from collections.abc import Iterable

from starlette.middleware.base import BaseHTTPMiddleware
from starlette.requests import Request
from starlette.responses import Response

DOCS_CSP = (
    "default-src 'none'; "
    "script-src 'self' 'unsafe-inline' https://cdn.jsdelivr.net; "
    "style-src 'self' 'unsafe-inline' https://cdn.jsdelivr.net; "
    "img-src 'self' data: https://fastapi.tiangolo.com; "
    "font-src 'self' https://cdn.jsdelivr.net; "
    "connect-src 'self'; "
    "frame-ancestors 'none'; base-uri 'none'; form-action 'none'"
)

SENSITIVE_PREFIXES = ("/api/v1/analyses", "/api/v1/auth/me")


def _is_https(request: Request) -> bool:
    forwarded = request.headers.get("x-forwarded-proto", "").split(",")[0].strip()
    return request.url.scheme == "https" or forwarded == "https"


class SecurityHeadersMiddleware(BaseHTTPMiddleware):
    def __init__(self, app, *, documentation_paths: Iterable[str] = ()) -> None:
        super().__init__(app)
        self._documentation_paths = frozenset(documentation_paths)

    async def dispatch(self, request: Request, call_next) -> Response:
        response = await call_next(request)
        path = request.url.path

        response.headers.setdefault("X-Content-Type-Options", "nosniff")
        response.headers.setdefault("X-Frame-Options", "DENY")
        response.headers.setdefault("Referrer-Policy", "no-referrer")
        if _is_https(request):
            response.headers.setdefault(
                "Strict-Transport-Security", "max-age=31536000"
            )

        if path in self._documentation_paths:
            response.headers.setdefault("Cache-Control", "no-store")
            response.headers.setdefault("Content-Security-Policy", DOCS_CSP)
        elif path.startswith(SENSITIVE_PREFIXES):
            response.headers["Cache-Control"] = "private, no-store"
        elif path == "/api/v1/health":
            response.headers.setdefault("Cache-Control", "no-store")

        return response
