"""Comprobaciones de acceso y recuperación contra Render; sin secretos en reportes.

Ejecutar: back/.venv/Scripts/python.exe -m pytest docs/pruebas-etapa-1/test_render.py -q -rs
Las pruebas con cuentas/datos se omiten si faltan las variables de entorno.
"""

from __future__ import annotations

import os
from io import BytesIO
from pathlib import Path
from uuid import uuid4

import httpx
import pytest
from PIL import Image


BASE = "https://nerilum-tcsm.onrender.com/api/v1"


@pytest.fixture(scope="module")
def client():
    with httpx.Client(base_url=BASE, timeout=35, follow_redirects=False) as session:
        yield session


def _auth(name: str) -> dict[str, str]:
    token = os.environ.get(name)
    if not token:
        pytest.skip(f"Falta {name} (JWT de cuenta de prueba)")
    return {"Authorization": f"Bearer {token}"}


def test_health_public(client):
    response = client.get("/health")
    assert response.status_code == 200
    assert response.json()["status"] == "ok"


@pytest.mark.parametrize("method,path", [
    ("GET", "/auth/me"),
    ("GET", "/analyses"),
    ("GET", "/analyses/an_not_found"),
    ("GET", "/analyses/an_not_found/image"),
    ("POST", "/analyses/preview"),
])
def test_protected_routes_reject_anonymous(client, method, path):
    response = client.request(method, path)
    assert response.status_code == 401
    assert response.json()["error"]["code"] == "invalid_token"


def test_malformed_token_rejected_without_leaking_token(client):
    response = client.get("/auth/me", headers={"Authorization": "Bearer not.a.jwt"})
    assert response.status_code == 401
    assert response.json()["error"]["code"] == "invalid_token"
    assert "not.a.jwt" not in response.text


def test_account_b_cannot_read_a_analysis_or_image(client):
    # ID de un registro de prueba perteneciente a A; no se imprime en el reporte.
    a = _auth("NERILUM_TEST_TOKEN_A")
    b = _auth("NERILUM_TEST_TOKEN_B")
    analysis_id = os.environ.get("NERILUM_TEST_ANALYSIS_ID_A")
    if not analysis_id:
        pytest.skip("Falta NERILUM_TEST_ANALYSIS_ID_A")
    own = client.get(f"/analyses/{analysis_id}", headers=a)
    assert own.status_code == 200
    assert own.json()["has_image"] is True
    own_image = client.get(f"/analyses/{analysis_id}/image", headers=a)
    assert own_image.status_code == 200
    assert own_image.headers["content-type"].startswith("image/")
    assert client.get(f"/analyses/{analysis_id}", headers=b).status_code == 404
    assert client.get(f"/analyses/{analysis_id}/image", headers=b).status_code == 404
    history = client.get("/analyses?limit=100", headers=b)
    assert history.status_code == 200
    assert all(item["id"] != analysis_id for item in history.json()["items"])


def test_replay_after_lost_response_is_idempotent(client):
    if os.environ.get("NERILUM_RUN_WRITE_TEST") != "1":
        pytest.skip("Activar explícitamente NERILUM_RUN_WRITE_TEST=1 (crea un registro)")
    headers = _auth("NERILUM_TEST_TOKEN_A")
    image_path = os.environ.get("NERILUM_TEST_IMAGE")
    if not image_path:
        pytest.skip("Falta NERILUM_TEST_IMAGE (imagen de prueba autorizada)")
    image = Path(image_path).read_bytes()
    assert image, "Imagen de prueba vacía"
    with Image.open(BytesIO(image)) as decoded:
        image_format = decoded.format
        decoded.verify()
    if image_format not in ("PNG", "JPEG"):
        pytest.fail("Se requiere una imagen PNG o JPEG de prueba")
    filename = "test-mri.png" if image_format == "PNG" else "test-mri.jpg"
    mime = "image/png" if image_format == "PNG" else "image/jpeg"

    preview = client.post("/analyses/preview", headers=headers,
                          files={"file": (filename, image, mime)})
    assert preview.status_code == 200
    proof = preview.json()["save_proof"]
    name = f"Ensayo etapa 1 {uuid4().hex[:8]}"

    def save():
        return client.post("/analyses/save-with-image", headers=headers,
                           data={"save_proof": proof, "display_name": name},
                           files={"file": (filename, image, mime)})

    first = save()
    assert first.status_code == 201
    # Simular respuesta perdida: ignorar el primer resultado y reenviar exactamente
    # la misma solicitud, sin crear ni modificar otros registros.
    replay = save()
    assert replay.status_code == 200
    assert replay.json()["id"] == first.json()["id"]
    assert replay.json()["has_image"] is True
    detail = client.get(f"/analyses/{first.json()['id']}", headers=headers)
    assert detail.status_code == 200
    assert detail.json()["id"] == replay.json()["id"]
