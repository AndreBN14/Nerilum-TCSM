"""Comprueba el rate limit en el staging con límite bajo."""

from __future__ import annotations

import json
import os
from pathlib import Path

import httpx

STATE = Path(os.environ.get("STAGE_STATE_DIR") or Path(os.environ.get("TEMP", ".")) / "nerilum-stage")


def main() -> None:
    state = json.loads((STATE / "state.json").read_text(encoding="utf-8"))
    base = state["base_url"]
    token_a = (STATE / "token-a.txt").read_text(encoding="utf-8").strip()
    token_b = (STATE / "token-b.txt").read_text(encoding="utf-8").strip()
    headers_a = {"Authorization": f"Bearer {token_a}"}
    headers_b = {"Authorization": f"Bearer {token_b}"}

    with httpx.Client(base_url=base, timeout=30) as client:
        statuses = []
        last = None
        for _ in range(7):
            last = client.get("/analyses", params={"limit": 1}, headers=headers_a)
            statuses.append(last.status_code)
        health = client.get("/health")
        other = client.get("/analyses", params={"limit": 1}, headers=headers_b)
        result = {
            "statuses": statuses,
            "limited": last.status_code if last else None,
            "retry_after": last.headers.get("retry-after") if last else None,
            "rate_limit_limit": last.headers.get("ratelimit-limit") if last else None,
            "rate_limit_remaining": last.headers.get("ratelimit-remaining") if last else None,
            "health_exempt": health.status_code,
            "other_token": other.status_code,
        }
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
