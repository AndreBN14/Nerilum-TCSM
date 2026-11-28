"""Comprobación funcional del staging local (sin tocar producción)."""

from __future__ import annotations

import json
import os
import sys
from pathlib import Path

import httpx

STATE = Path(os.environ.get("STAGE_STATE_DIR") or Path(os.environ.get("TEMP", ".")) / "nerilum-stage")


def token(name: str) -> str:
    return (STATE / name).read_text(encoding="utf-8").strip()


def main() -> None:
    state = json.loads((STATE / "state.json").read_text(encoding="utf-8"))
    base = state["base_url"]
    image = Path(state["image_file"]).read_bytes()
    a = {"Authorization": f"Bearer {token('token-a.txt')}"}
    b = {"Authorization": f"Bearer {token('token-b.txt')}"}
    result: dict[str, object] = {}

    with httpx.Client(base_url=base, timeout=60) as client:
        health = client.get("/health")
        assert health.status_code == 200, health.text
        assert health.json()["model_ready"] is True
        assert health.headers["cache-control"] == "no-store"
        result["health"] = health.json()

        list_a = client.get("/analyses", params={"limit": 100}, headers=a)
        assert list_a.status_code == 200, list_a.text
        assert list_a.headers["cache-control"] == "private, no-store"
        result["a_total_initial"] = list_a.json()["total"]
        assert result["a_total_initial"] >= 31

        list_b = client.get("/analyses", params={"limit": 100}, headers=b)
        assert list_b.status_code == 200, list_b.text
        result["b_total"] = list_b.json()["total"]
        assert result["b_total"] == 5

        image_a = client.get(f"/analyses/{state['analysis_id_a']}/image", headers=a)
        assert image_a.status_code == 200, image_a.text
        assert image_a.content == image
        assert image_a.headers["content-type"].startswith("image/jpeg")
        assert image_a.headers["cache-control"] == "private, no-store"
        result["image_a_bytes"] = len(image_a.content)

        image_b = client.get(f"/analyses/{state['analysis_id_a']}/image", headers=b)
        assert image_b.status_code == 404, image_b.text
        result["b_cannot_read_a_image"] = image_b.status_code

        detail_b = client.get(f"/analyses/{state['analysis_id_a']}", headers=b)
        assert detail_b.status_code == 404, detail_b.text
        result["b_cannot_read_a_detail"] = detail_b.status_code

        preview = client.post(
            "/analyses/preview",
            headers=a,
            files={"file": ("mri.jpg", image, "image/jpeg")},
        )
        assert preview.status_code == 200, preview.text
        proof = preview.json()["save_proof"]
        result["preview_category"] = preview.json()["category"]

        saved = client.post(
            "/analyses/save-with-image",
            headers=a,
            files={"file": ("mri.jpg", image, "image/jpeg")},
            data={"save_proof": proof, "display_name": "Smoke staging"},
        )
        assert saved.status_code in (200, 201), saved.text
        saved_body = saved.json()
        assert saved_body["has_image"] is True
        result["saved_id"] = saved_body["id"]
        result["saved_status"] = saved.status_code

        saved_image = client.get(f"/analyses/{saved_body['id']}/image", headers=a)
        assert saved_image.status_code == 200, saved_image.text
        assert saved_image.content == image
        result["saved_image_bytes"] = len(saved_image.content)

        list_after = client.get("/analyses", params={"limit": 100}, headers=a)
        assert list_after.status_code == 200
        result["a_total_after"] = list_after.json()["total"]
        assert result["a_total_after"] == result["a_total_initial"] + 1

    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    sys.exit(main())
