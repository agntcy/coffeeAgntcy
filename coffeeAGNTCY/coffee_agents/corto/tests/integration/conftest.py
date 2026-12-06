# Copyright AGNTCY Contributors (https://github.com/agntcy)
# SPDX-License-Identifier: Apache-2.0
"""
Pytest fixtures using the simple ProcessRunner.
Replace prior xprocess usage with these.
"""

import os
import re
import sys
import time
from pathlib import Path

import pytest
from fastapi.testclient import TestClient
from llm_testkit.serve import free_port
from tests.integration.helpers.docker_helpers import down, up
from tests.integration.helpers.process_helper import ProcessRunner

AGENTS = {
    "farm": {
        "cmd": ["python", "-m", "farm.farm_server", "--no-reload"],
        "ready_pattern": "Agent ready",
    }
}

_ACTIVE_RUNNERS = []

CORTO_DIR = Path(__file__).resolve().parents[2]

# ---------------- utils ----------------


def _base_env():
    return {
        **os.environ,
        "PYTHONPATH": CORTO_DIR,
        "ENABLE_HTTP": "true",
        # Host subprocesses must use loopback, not Docker service names.
        "SLIM_SERVER": "127.0.0.1:46357",
        "NATS_SERVER": "127.0.0.1:4222",
        "TRANSPORT_SERVER_ENDPOINT": "http://127.0.0.1:46357",
        # CI has no SLIM_SHARED_SECRET; let the farm fall back to the placeholder.
        "SLIM_ALLOW_PLACEHOLDER_SECRET": os.environ.get(
            "SLIM_ALLOW_PLACEHOLDER_SECRET", "true"
        ),
    }


def _purge_modules(prefixes):
    to_delete = [
        m
        for m in list(sys.modules)
        if any(m == p or m.startswith(p + ".") for p in prefixes)
    ]
    for m in to_delete:
        sys.modules.pop(m, None)


# ---------------- session infra ----------------
files = ["docker-compose.yaml"]
if Path("docker-compose.override.yaml").exists():
    files.append("docker-compose.override.yaml")


def _shutdown_otel_sdk():
    """Flush and shutdown the OpenTelemetry SDK in this process before docker is
    brought down. Prevents 'Connection refused' to localhost:4318 and
    'I/O operation on closed file' when the SDK's background thread or atexit
    hook runs after the collector is gone and pytest has closed stdout/stderr.
    """
    try:
        from opentelemetry import metrics, trace

        tp = trace.get_tracer_provider()
        mp = metrics.get_meter_provider()
        for _name, provider in [("TracerProvider", tp), ("MeterProvider", mp)]:
            if hasattr(provider, "force_flush"):
                provider.force_flush(timeout_millis=5_000)
            if hasattr(provider, "shutdown"):
                provider.shutdown()
    except Exception:  # noqa: BLE001
        pass


@pytest.fixture(scope="session", autouse=True)
def orchestrate_session_services():
    print("\n--- Setting up session level service integrations ---")
    setup_transports()
    setup_observability()
    setup_identity()
    print("--- Session level service setup complete. Tests can now run ---")
    yield
    _shutdown_otel_sdk()
    down(files)


def setup_transports():
    _startup_slim()
    _startup_nats()


def setup_observability():
    _startup_clickhouse()
    _startup_otel_collector()
    _startup_grafana()


def setup_identity():
    pass


def _startup_slim():
    up(files, ["slim"])


def _startup_nats():
    up(files, ["nats"])


def _startup_grafana():
    up(files, ["grafana"])


def _startup_clickhouse():
    up(files, ["clickhouse-server"])


def _startup_otel_collector():
    up(files, ["otel-collector"])
    time.sleep(10)


# ---------------- per-test config ----------------


@pytest.fixture(scope="function")
def transport_config(request):
    return dict(getattr(request, "param", {}) or {})


@pytest.fixture(scope="function")
def agent_specs(request):
    """
    Select agents via @pytest.mark.agents([...])

    Each entry can be:
      - dict: {"name": str, "cmd": list[str], "ready_pattern": str?}
      - string module path: "agents.supervisors.auction.main" (runs with python -m)
    """
    m = request.node.get_closest_marker("agents")
    if not m:
        return []
    specs = m.args[0] if m.args else m.kwargs.get("specs", [])
    return [_normalize_agent_spec(s) for s in specs]


def _normalize_agent_spec(spec):
    """
    Return a dict: {"name": str, "cmd": list[str], "ready_pattern": str}
    """
    if isinstance(spec, dict):
        name = spec.get("name")
        cmd = spec.get("cmd")
        if not name:
            # try to derive a name from cmd or module
            name = _derive_name_from_spec(spec)
        ready = spec.get("ready_pattern", "Agent ready")
        return {"name": name, "cmd": cmd, "ready_pattern": ready}

    if isinstance(spec, str):
        # If it's a python module path like "a.b.c", run it via python -m
        if re.match(r"^[a-zA-Z_][\w\.]*$", spec):
            return {
                "name": spec.split(".")[-1],
                "cmd": ["python", "-m", spec],
                "ready_pattern": "Agent ready",
            }
        raise ValueError(f"Unrecognized agent spec string: {spec!r}")

    raise TypeError(f"Agent spec must be dict or module string, got: {type(spec)}")


def _derive_name_from_spec(spec: dict) -> str:
    if "name" in spec and spec["name"]:
        return spec["name"]
    if "cmd" in spec and spec["cmd"]:
        # e.g., ["python", "-m", "agents.foo.bar"] → "bar"
        parts = list(spec["cmd"])
        try:
            if "-m" in parts:
                mod = parts[parts.index("-m") + 1]
                return mod.split(".")[-1]
        except Exception:
            pass
        # fallback to first arg
        return Path(parts[0]).name
    return "agent"


# ---------------- generic agent fixture ----------------


@pytest.fixture(scope="function")
def agents_up(request, transport_config):
    """
    Start one or more registered agents via @pytest.mark.agents([...]).
    Example:
        @pytest.mark.agents(["brazil-farm", "weather-mcp"])
        def test_things(agents_up): ...
    """
    m = request.node.get_closest_marker("agents")
    agent_names = (
        (m.args[0] if m and m.args else m.kwargs.get("names", [])) if m else []
    )

    runners: list[ProcessRunner] = []

    for name in agent_names:
        spec = AGENTS.get(name)
        if not spec:
            raise ValueError(f"Unknown agent: {name!r}. Add it to AGENTS dict.")

        env = _base_env()
        env.update(transport_config or {})
        env["FARM_AGENT_PORT"] = "19099"  # don't collide with docker farm on 9999

        print(f"\n--- Starting {name} ---")
        runner = ProcessRunner(
            name=name,
            cmd=spec["cmd"],
            cwd=str(CORTO_DIR),
            env=env,
            ready_pattern=spec.get("ready_pattern", "Agent ready"),
            # A cold start (first run after the infra came up) can take longer than 30s.
            timeout_s=120.0,
            log_dir=Path(CORTO_DIR) / ".pytest-logs",
        ).start()
        _ACTIVE_RUNNERS.append(runner)

        try:
            runner.wait_ready()
        except TimeoutError:
            print(f"--- {name} logs: {runner.log_path}")
            runner.stop()
            raise

        print(f"--- {name} ready (logs: {runner.log_path}) ---")
        runners.append(runner)

    try:
        yield
    finally:
        for r in runners:
            print(f"--- Stopping {r.name} ---")
            r.stop()


# ---------------- client ----------------


@pytest.fixture
def supervisor_client(transport_config, monkeypatch):
    for k, v in _base_env().items():
        monkeypatch.setenv(k, str(v))
    for k, v in transport_config.items():
        monkeypatch.setenv(k, v)

    _purge_modules(
        [
            "exchange",
            "config.config",
        ]
    )

    import importlib

    import exchange.main as exchange_main

    importlib.reload(exchange_main)

    app = exchange_main.app
    with TestClient(app) as client:
        yield client


@pytest.fixture
def exchange_server(transport_config):
    """The exchange supervisor as a real HTTP server, for the UI tests.

    A browser cannot reach the in-process ``supervisor_client``. The server
    runs as a subprocess on ``UI_EXCHANGE_PORT`` (or a free port) and answers
    to the origin of the frontend in ``UI_FRONTEND_ORIGIN``. It uses the
    environment of the test run, so it talks to the model the run chose.
    """
    port = int(os.environ.get("UI_EXCHANGE_PORT") or free_port())
    env = _base_env()
    env.update(transport_config)
    origin = os.environ.get("UI_FRONTEND_ORIGIN")
    if origin:
        env["CORS_ALLOWED_ORIGINS"] = origin
    runner = ProcessRunner(
        name="exchange",
        cmd=[
            "python",
            "-m",
            "uvicorn",
            "exchange.main:app",
            "--host",
            "127.0.0.1",
            "--port",
            str(port),
        ],
        cwd=str(CORTO_DIR),
        env=env,
        ready_pattern="Application startup complete",
        timeout_s=120.0,
        log_dir=Path(CORTO_DIR) / ".pytest-logs",
    ).start()
    _ACTIVE_RUNNERS.append(runner)
    try:
        runner.wait_ready()
    except TimeoutError:
        runner.stop()
        raise
    try:
        yield f"http://127.0.0.1:{port}"
    finally:
        runner.stop()
