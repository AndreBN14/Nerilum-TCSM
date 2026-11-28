"""Servidor JWKS local para el staging. Solo escucha en 127.0.0.1."""

from __future__ import annotations

import json
import os
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from jwks import DEFAULT_KID, jwks_document, load_or_create_key

PORT = int(os.environ.get("STAGE_JWKS_PORT", "9100"))
KEY = load_or_create_key()


class Handler(BaseHTTPRequestHandler):
    def do_GET(self) -> None:  # noqa: N802
        if self.path == "/auth/v1/.well-known/jwks.json":
            body = json.dumps(jwks_document(KEY, DEFAULT_KID)).encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if self.path == "/health":
            body = b'{"status":"ok"}'
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        self.send_error(404)

    def log_message(self, format: str, *args) -> None:  # noqa: A002
        return


if __name__ == "__main__":
    server = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
    print(f"JWKS local en http://127.0.0.1:{PORT}/auth/v1/.well-known/jwks.json", flush=True)
    server.serve_forever()
