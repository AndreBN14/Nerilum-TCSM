"""Pruebas de recuperación y fallos controlados del staging local."""

from __future__ import annotations

import json
import os
import subprocess
import sys
import time
from pathlib import Path

import httpx

HERE = Path(__file__).resolve().parent
STATE = Path(os.environ.get("STAGE_STATE_DIR") or Path(os.environ.get("TEMP", ".")) / "nerilum-stage")
CONTAINER = "nerilum-stage-postgres"


def token(name: str) -> str:
    return (STATE / name).read_text(encoding="utf-8").strip()


def state() -> dict:
    return json.loads((STATE / "state.json").read_text(encoding="utf-8"))


def main() -> None:
    data = state()
    base = data["base_url"]
    image = Path(data["image_file"]).read_bytes()
    result: dict[str, object] = {}
    headers = {"Authorization": f"Bearer {token('token-a.txt')}"}

    with httpx.Client(base_url=base, timeout=20) as client:
        before = client.get("/analyses", params={"limit": 100}, headers=headers)
        assert before.status_code == 200, before.text
        total_before = before.json()["total"]

        subprocess.run(["docker", "pause", CONTAINER], check=True, capture_output=True)
        try:
            started = time.perf_counter()
            down = client.get("/analyses", params={"limit": 20}, headers=headers)
            elapsed = round((time.perf_counter() - started) * 1000, 1)
            health = client.get("/health")
            result["database_pause"] = {
                "list_status": down.status_code,
                "list_ms": elapsed,
                "retry_after": down.headers.get("retry-after"),
                "body": down.text[:200],
                "health_status": health.status_code,
                "health_model_ready": health.json().get("model_ready"),
            }
        finally:
            subprocess.run(["docker", "unpause", CONTAINER], check=True, capture_output=True)
        for _ in range(30):
            recovered = client.get("/analyses", params={"limit": 1}, headers=headers)
            if recovered.status_code == 200:
                break
            time.sleep(1)
        result["database_recovered"] = recovered.status_code

        flag = STATE / "inference.fail"
        flag.write_text("1", encoding="utf-8")
        try:
            failed = client.post(
                "/analyses/preview",
                headers=headers,
                files={"file": ("mri.jpg", image, "image/jpeg")},
            )
            result["inference_failure"] = {
                "status": failed.status_code,
                "body": failed.text[:200],
            }
        finally:
            flag.unlink(missing_ok=True)
        after_inference = client.post(
            "/analyses/preview",
            headers=headers,
            files={"file": ("mri.jpg", image, "image/jpeg")},
        )
        result["inference_recovered"] = after_inference.status_code

        storage_flag = STATE / "storage.fail"
        storage_flag.write_text("1", encoding="utf-8")
        try:
            failed = client.get(f"/analyses/{data['analysis_id_a']}/image", headers=headers)
            result["storage_failure"] = {
                "status": failed.status_code,
                "body": failed.text[:200],
            }
        finally:
            storage_flag.unlink(missing_ok=True)
        after_storage = client.get(f"/analyses/{data['analysis_id_a']}/image", headers=headers)
        result["storage_recovered"] = after_storage.status_code

        preview = client.post(
            "/analyses/preview",
            headers=headers,
            files={"file": ("mri.jpg", image, "image/jpeg")},
        )
        proof = preview.json()["save_proof"]
        first = client.post(
            "/analyses/save-with-image",
            headers=headers,
            files={"file": ("mri.jpg", image, "image/jpeg")},
            data={"save_proof": proof, "display_name": "Recovery idempotente"},
        )
        second = client.post(
            "/analyses/save-with-image",
            headers=headers,
            files={"file": ("mri.jpg", image, "image/jpeg")},
            data={"save_proof": proof, "display_name": "Recovery idempotente"},
        )
        after = client.get("/analyses", params={"limit": 100}, headers=headers)
        result["idempotency"] = {
            "first_status": first.status_code,
            "second_status": second.status_code,
            "same_id": first.json().get("id") == second.json().get("id"),
            "total_before": total_before,
            "total_after": after.json()["total"],
            "delta": after.json()["total"] - total_before,
        }

    started = time.perf_counter()
    restart = subprocess.run(
        [sys.executable, str(HERE / "orchestrator.py"), "restart"],
        capture_output=True, text=True, timeout=300,
    )
    restart_seconds = round(time.perf_counter() - started, 2)
    result["restart"] = {
        "returncode": restart.returncode,
        "seconds": restart_seconds,
        "stdout_tail": restart.stdout.strip().splitlines()[-3:],
    }
    if restart.returncode == 0:
        data = state()
        with httpx.Client(base_url=data["base_url"], timeout=60) as client:
            headers = {"Authorization": f"Bearer {token('token-a.txt')}"}
            health = client.get("/health")
            listing = client.get("/analyses", params={"limit": 1}, headers=headers)
            result["after_restart"] = {
                "health": health.status_code,
                "model_ready": health.json().get("model_ready"),
                "list": listing.status_code,
                "total": listing.json().get("total"),
            }

    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
