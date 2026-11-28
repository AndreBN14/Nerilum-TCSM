"""Benchmark controlado del staging local con latencia, CPU y memoria."""

from __future__ import annotations

import argparse
import json
import os
import statistics
import subprocess
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import httpx

STATE = Path(os.environ.get("STAGE_STATE_DIR") or Path(os.environ.get("TEMP", ".")) / "nerilum-stage")


def token(name: str) -> str:
    return (STATE / name).read_text(encoding="utf-8").strip()


def _process_ids(pid: int) -> list[int]:
    """El ``python.exe`` del venv es un lanzador: el proceso real es su hijo."""
    command = (
        "Get-CimInstance Win32_Process | Select-Object ProcessId,ParentProcessId "
        "| ConvertTo-Json -Compress"
    )
    try:
        result = subprocess.run(
            ["powershell", "-NoProfile", "-Command", command],
            capture_output=True, text=True, timeout=20, check=True,
        )
        rows = json.loads(result.stdout)
    except (OSError, subprocess.SubprocessError, json.JSONDecodeError):
        return [pid]
    if isinstance(rows, dict):
        rows = [rows]
    children: dict[int, list[int]] = {}
    for row in rows:
        parent = row.get("ParentProcessId")
        child = row.get("ProcessId")
        if isinstance(parent, int) and isinstance(child, int):
            children.setdefault(parent, []).append(child)
    found: list[int] = []
    queue = [pid]
    while queue:
        current = queue.pop(0)
        found.append(current)
        queue.extend(children.get(current, []))
    return found


def process_stats(pid: int) -> dict | None:
    ids = _process_ids(pid)
    command = (
        f"Get-Process -Id {','.join(str(item) for item in ids)} | "
        "Select-Object Id,CPU,WorkingSet64,PrivateMemorySize64,Threads "
        "| ConvertTo-Json -Compress"
    )
    try:
        result = subprocess.run(
            ["powershell", "-NoProfile", "-Command", command],
            capture_output=True, text=True, timeout=20, check=True,
        )
        rows = json.loads(result.stdout)
        if isinstance(rows, dict):
            rows = [rows]
        # El proceso de la API es el que más memoria usa del árbol.
        data = max(rows, key=lambda item: item.get("WorkingSet64") or 0)
        threads = data.get("Threads") or []
        return {
            "pid": data.get("Id"),
            "cpu_seconds": data.get("CPU"),
            "rss_mib": round((data.get("WorkingSet64") or 0) / 1048576, 1),
            "private_mib": round((data.get("PrivateMemorySize64") or 0) / 1048576, 1),
            "threads": len(threads) if isinstance(threads, list) else threads,
        }
    except (OSError, subprocess.SubprocessError, json.JSONDecodeError, TypeError):
        return None


def run_scenario(name: str, fn, concurrency: int, total: int, pid: int) -> dict:
    before = process_stats(pid)
    started = time.perf_counter()
    latencies: list[float] = []
    errors = 0

    def one(_: int) -> None:
        nonlocal errors
        begin = time.perf_counter()
        try:
            response = fn()
            if response.status_code >= 400:
                errors += 1
        except Exception:
            errors += 1
        finally:
            latencies.append((time.perf_counter() - begin) * 1000)

    with ThreadPoolExecutor(max_workers=concurrency) as pool:
        list(pool.map(one, range(total)))
    elapsed = time.perf_counter() - started
    after = process_stats(pid)
    latencies.sort()

    def percentile(value: float) -> float:
        index = min(len(latencies) - 1, int(round((value / 100) * len(latencies) + 0.5)) - 1)
        return round(latencies[max(index, 0)], 2)

    cpu = None
    if before and after and before.get("cpu_seconds") is not None:
        cpu = round(
            ((after["cpu_seconds"] - before["cpu_seconds"]) / elapsed) * 100, 1
        )
    return {
        "name": name,
        "concurrency": concurrency,
        "requests": total,
        "errors": errors,
        "elapsed_s": round(elapsed, 2),
        "throughput_rps": round(total / elapsed, 2),
        "latency_ms": {
            "avg": round(statistics.fmean(latencies), 2),
            "p50": percentile(50),
            "p95": percentile(95),
            "p99": percentile(99),
            "max": round(latencies[-1], 2),
        },
        "cpu_percent_of_one_core": cpu,
        "rss_mib": after.get("rss_mib") if after else None,
        "private_mib": after.get("private_mib") if after else None,
        "threads": after.get("threads") if after else None,
    }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()

    state = json.loads((STATE / "state.json").read_text(encoding="utf-8"))
    base = state["base_url"]
    pid = int(state["app_pid"])
    image = Path(state["image_file"]).read_bytes()
    headers = {"Authorization": f"Bearer {token('token-a.txt')}"}
    analysis_id = state["analysis_id_a"]

    with httpx.Client(base_url=base, headers=headers, timeout=60) as client:
        for _ in range(5):
            client.get("/analyses", params={"limit": 20})
            client.post(
                "/analyses/preview",
                files={"file": ("mri.jpg", image, "image/jpeg")},
            )

        scenarios = [
            run_scenario(
                "list", lambda: client.get("/analyses", params={"limit": 20}),
                1, 30, pid,
            ),
            run_scenario(
                "list", lambda: client.get("/analyses", params={"limit": 20}),
                10, 100, pid,
            ),
            run_scenario(
                "list", lambda: client.get("/analyses", params={"limit": 20}),
                50, 300, pid,
            ),
            run_scenario(
                "preview",
                lambda: client.post(
                    "/analyses/preview",
                    files={"file": ("mri.jpg", image, "image/jpeg")},
                ),
                1, 30, pid,
            ),
            run_scenario(
                "preview",
                lambda: client.post(
                    "/analyses/preview",
                    files={"file": ("mri.jpg", image, "image/jpeg")},
                ),
                10, 100, pid,
            ),
            run_scenario(
                "image",
                lambda: client.get(f"/analyses/{analysis_id}/image"),
                10, 100, pid,
            ),
        ]

    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(json.dumps(scenarios, indent=2), encoding="utf-8")
    print(json.dumps(scenarios, indent=2))


if __name__ == "__main__":
    main()
