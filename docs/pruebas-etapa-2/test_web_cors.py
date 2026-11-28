"""Contrato HTTP publicado para el portal Vercel; sin cuentas ni escrituras."""

import httpx
import pytest


API = "https://nerilum-tcsm.onrender.com/api/v1"
WEB = "https://nerilum-tcsm-frontend.vercel.app"


@pytest.mark.parametrize("path,method,headers", [
    ("/analyses", "GET", "authorization"),
    ("/analyses/preview", "POST", "authorization,content-type"),
    ("/analyses/save-with-image", "POST", "authorization,content-type"),
])
def test_browser_preflight_allows_vercel(path, method, headers):
    with httpx.Client(timeout=30) as client:
        response = client.options(
            API + path,
            headers={
                "Origin": WEB,
                "Access-Control-Request-Method": method,
                "Access-Control-Request-Headers": headers,
            },
        )
    assert response.status_code == 200
    assert response.headers["access-control-allow-origin"] == WEB
    allowed = response.headers["access-control-allow-headers"].lower()
    assert all(header in allowed for header in headers.split(","))


def test_unknown_origin_is_not_allowed():
    with httpx.Client(timeout=30) as client:
        response = client.options(API + "/analyses", headers={
            "Origin": "https://untrusted.example",
            "Access-Control-Request-Method": "GET",
            "Access-Control-Request-Headers": "authorization",
        })
    assert response.status_code == 400
    assert "access-control-allow-origin" not in response.headers


def test_web_and_api_health_are_public():
    with httpx.Client(timeout=30, follow_redirects=True) as client:
        web = client.get(WEB)
        health = client.get(API + "/health")
    assert web.status_code == 200
    assert "text/html" in web.headers["content-type"]
    assert health.status_code == 200
    assert health.json()["status"] == "ok"
