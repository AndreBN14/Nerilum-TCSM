"""Soak corto (3 min) con muestreo de memoria/CPU del proceso de la API."""

from __future__ import annotations

import json
import os
import subprocess
import time
from pathlib import Path

from bench import process_stats

HERE = Path(__file__).resolve().parent
STATE = Path(os.environ.get("STAGE_STATE_DIR") or Path(os.environ.get("TEMP", ".")) / "nerilum-stage")
OUT = HERE.parent / "evidencias" / "soak.json"
SUMMARY = HERE.parent / "evidencias" / "k6-soak-summary.json"


def main() -> None:
    state = json.loads((STATE / "state.json").read_text(encoding="utf-8"))
    token = (STATE / "token-a.txt").read_text(encoding="utf-8").strip()
    env = os.environ.copy()
    env.update({"TOKEN": token, "BASE_URL": state["base_url"]})
    pid = int(state["app_pid"])

    samples: list[dict] = []
    started = time.perf_counter()
    process = subprocess.Popen(
        ["k6", "run", "--quiet", "--summary-export", str(SUMMARY), str(HERE / "k6-soak.js")],
        cwd=HERE, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
    )
    while process.poll() is None:
        snapshot = process_stats(pid)
        if snapshot:
            snapshot["elapsed_s"] = round(time.perf_counter() - started, 1)
            samples.append(snapshot)
        time.sleep(20)
    output = process.communicate()[0]
    elapsed = round(time.perf_counter() - started, 1)

    summary = {}
    if SUMMARY.exists():
        summary = json.loads(SUMMARY.read_text(encoding="utf-8")).get("metrics", {})

    def values(name: str) -> dict:
        return summary.get(name, {})

    result = {
        "exit_code": process.returncode,
        "elapsed_s": elapsed,
        "samples": samples,
        "max_rss_mib": max((item["rss_mib"] for item in samples), default=None),
        "max_private_mib": max((item["private_mib"] for item in samples), default=None),
        "max_threads": max((item["threads"] for item in samples), default=None),
        "http_reqs": values("http_reqs"),
        "http_req_failed": values("http_req_failed"),
        "http_req_duration": values("http_req_duration"),
        "checks": values("checks"),
        "output_tail": output.strip().splitlines()[-5:],
    }
    OUT.write_text(json.dumps(result, indent=2), encoding="utf-8")
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
