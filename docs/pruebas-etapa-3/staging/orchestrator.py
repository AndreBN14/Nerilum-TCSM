"""Arranca y detiene el staging local completo (PostgreSQL + JWKS + API)."""

from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
PYTHON = sys.executable
STAGE = Path(os.environ.get("STAGE_STATE_DIR") or Path(os.environ.get("TEMP", ".")) / "nerilum-stage")
LOGS = STAGE / "logs"
STATE = STAGE / "state.json"
CONTAINER = "nerilum-stage-postgres"
DSN = os.environ.get(
    "STAGE_DATABASE_URL",
    "postgresql://postgres:nerilum_stage_local@127.0.0.1:55433/nerilum_stage?connect_timeout=3",
)
BASE = "http://127.0.0.1:8010/api/v1"
A = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
B = "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"


def _env() -> dict[str, str]:
    env = os.environ.copy()
    env.update(
        {
            "STAGE_STATE_DIR": str(STAGE),
            "STAGE_DATABASE_URL": DSN,
            "STAGE_SUPABASE_URL": "http://127.0.0.1:9100",
            "STAGE_STORAGE_DIR": str(STAGE / "storage"),
            "STAGE_KEY_FILE": str(STAGE / "jwks-key.pem"),
        }
    )
    return env


def _run(args: list[str], *, timeout: int = 300) -> subprocess.CompletedProcess:
    return subprocess.run(
        args, cwd=HERE, env=_env(), check=True, timeout=timeout,
        capture_output=True, text=True,
    )


def _wait(url: str, *, timeout: float = 120.0, predicate=None) -> dict | str:
    deadline = time.time() + timeout
    last: Exception | None = None
    while time.time() < deadline:
        try:
            with urllib.request.urlopen(url, timeout=3) as response:
                body = response.read().decode("utf-8")
                if predicate is None or predicate(body):
                    try:
                        return json.loads(body)
                    except json.JSONDecodeError:
                        return body
        except (urllib.error.URLError, TimeoutError, ConnectionError) as exc:
            last = exc
        time.sleep(1)
    raise RuntimeError(f"Timeout esperando {url}: {last}")


def _docker_ready() -> None:
    try:
        subprocess.run(
            ["docker", "version", "--format", "{{.Server.Version}}"],
            check=True, capture_output=True, text=True, timeout=30,
        )
    except (FileNotFoundError, subprocess.CalledProcessError) as exc:
        raise RuntimeError("Docker no estÃ¡ disponible o no estÃ¡ iniciado.") from exc


def _start_postgres() -> None:
    _docker_ready()
    subprocess.run(
        ["docker", "rm", "-f", CONTAINER], capture_output=True, text=True, timeout=60
    )
    subprocess.run(
        [
            "docker", "run", "-d", "--rm", "--name", CONTAINER,
            "-e", "POSTGRES_PASSWORD=nerilum_stage_local",
            "-e", "POSTGRES_DB=nerilum_stage",
            "-p", "127.0.0.1:55433:5432",
            "postgres:17-alpine",
        ],
        check=True, capture_output=True, text=True, timeout=300,
    )
    deadline = time.time() + 120
    while time.time() < deadline:
        result = subprocess.run(
            ["docker", "exec", CONTAINER, "pg_isready", "-U", "postgres", "-d", "nerilum_stage"],
            capture_output=True, text=True,
        )
        if result.returncode == 0:
            return
        time.sleep(1)
    raise RuntimeError("PostgreSQL local no quedÃ³ listo.")


def _spawn(name: str, script: str) -> subprocess.Popen:
    LOGS.mkdir(parents=True, exist_ok=True)
    log = (LOGS / f"{name}.log").open("a", encoding="utf-8")
    return subprocess.Popen(
        [PYTHON, str(HERE / script)],
        cwd=HERE, env=_env(), stdout=log, stderr=subprocess.STDOUT,
        creationflags=getattr(subprocess, "CREATE_NEW_PROCESS_GROUP", 0),
    )


def _kill(pid: int) -> None:
    if os.name == "nt":
        subprocess.run(
            ["taskkill", "/PID", str(pid), "/T", "/F"],
            capture_output=True, text=True,
        )
        return
    try:
        os.kill(pid, 15)
    except ProcessLookupError:
        pass


def _stop() -> None:
    if STATE.exists():
        try:
            data = json.loads(STATE.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            data = {}
        for key in ("app_pid", "jwks_pid"):
            pid = data.get(key)
            if isinstance(pid, int):
                _kill(pid)
    subprocess.run(
        ["docker", "stop", CONTAINER], capture_output=True, text=True, timeout=60
    )
    STATE.unlink(missing_ok=True)


def start() -> None:
    STAGE.mkdir(parents=True, exist_ok=True)
    if STATE.exists():
        try:
            _wait(f"{BASE}/health", timeout=3)
            print("Staging ya estÃ¡ en marcha.")
            return
        except RuntimeError:
            _stop()

    _start_postgres()
    print("PostgreSQL listo.")
    _run([PYTHON, str(HERE / "prepare_db.py")])
    print("Migraciones aplicadas.")

    jwks = _spawn("jwks", "jwks_server.py")
    _wait("http://127.0.0.1:9100/health", timeout=30)
    print("JWKS listo.")

    app = _spawn("app", "serve.py")
    health = _wait(
        f"{BASE}/health",
        timeout=180,
        predicate=lambda body: '"model_ready":true' in body.replace(" ", ""),
    )
    print(f"API lista: {health}")

    seed = _run([PYTHON, str(HERE / "seed.py")])
    seeded = json.loads(seed.stdout)
    print("Datos sembrados.")

    token_a = STAGE / "token-a.txt"
    token_b = STAGE / "token-b.txt"
    _run([PYTHON, str(HERE / "issue_token.py"), "--sub", A, "--out", str(token_a)])
    _run([PYTHON, str(HERE / "issue_token.py"), "--sub", B, "--out", str(token_b)])
    print("Tokens locales emitidos (en archivos, no impresos).")

    state = {
        **seeded,
        "app_pid": app.pid,
        "jwks_pid": jwks.pid,
        "token_a": str(token_a),
        "token_b": str(token_b),
        "base_url": BASE,
        "postgres_container": CONTAINER,
    }
    STATE.write_text(json.dumps(state, indent=2), encoding="utf-8")
    print(json.dumps({k: state[k] for k in ("base_url", "analysis_id_a", "analysis_id_b")}, indent=2))


def status() -> None:
    result: dict[str, object] = {"state_file": str(STATE)}
    if STATE.exists():
        result["state"] = json.loads(STATE.read_text(encoding="utf-8"))
    try:
        result["health"] = _wait(f"{BASE}/health", timeout=5)
    except RuntimeError as exc:
        result["health_error"] = str(exc)
    print(json.dumps(result, indent=2))


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=("start", "stop", "restart", "status"))
    args = parser.parse_args()
    if args.command == "start":
        start()
    elif args.command == "stop":
        _stop()
    elif args.command == "restart":
        _stop()
        start()
    else:
        status()


if __name__ == "__main__":
    main()

