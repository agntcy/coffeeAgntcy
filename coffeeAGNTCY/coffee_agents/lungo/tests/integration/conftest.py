# Copyright AGNTCY Contributors (https://github.com/agntcy)
# SPDX-License-Identifier: Apache-2.0

"""
Pytest fixtures using the simple ProcessRunner.
Replace prior xprocess usage with these.
"""

import atexit
import contextlib
import os
from urllib.parse import urlparse

# Force OTel SDK on in tests so we get recording spans; without this NonRecordingSpan would be created (from disabled SDK) which has no .attributes.
os.environ["OTEL_SDK_DISABLED"] = "false"
os.environ.setdefault("OTLP_HTTP_ENDPOINT", "http://127.0.0.1:4318")
# Required by docker-compose interpolation for several services (compose config during up/down).
os.environ.setdefault("WORKFLOW_API_KEY", "TheAnswerIs42")

import re
import sys
import time
from pathlib import Path

import config.config  # noqa: F401 # Note: imports config.config to set environment variables.
import pytest
from fastapi.testclient import TestClient
from tests.integration._cluster_serve import in_cluster_mode
from tests.integration.helpers.docker_helpers import (
    _compose_logs,
    down,
    ensure_compose_profile,
    remove_container_if_exists,
    up,
    wait_for_tcp_port,
)
from tests.integration.helpers.open_meteo_stub import OpenMeteoStubServer
from tests.integration.helpers.process_helper import ProcessRunner

LUNGO_DIR = Path(__file__).resolve().parents[2]

# Observability stack services (otel-collector, clickhouse, grafana) use the compose profile.
ensure_compose_profile("observability")

_otel_shutdown_done = False

AGENTS = {
    # auction agents
    "brazil-farm": {
        "cmd": ["python", "-m", "agents.farms.brazil.farm_server", "--no-reload"],
        "ready_pattern": r"Agent ready",
    },
    "colombia-farm": {
        "cmd": ["python", "-m", "agents.farms.colombia.farm_server", "--no-reload"],
        "ready_pattern": r"Agent ready",
    },
    "vietnam-farm": {
        "cmd": ["python", "-m", "agents.farms.vietnam.farm_server", "--no-reload"],
        "ready_pattern": r"Agent ready",
        # A request must look the same whatever was asked before: recordings
        # and the UI run (one long run of the agents) depend on it.
        "env": {"VIETNAM_FARM_SESSION_PER_REQUEST": "true"},
    },
    "weather-mcp": {
        "cmd": ["uv", "run", "-m", "agents.mcp_servers.weather_service"],
        "ready_pattern": r"Agent ready",
    },
    # logistics agents
    "logistics-farm": {
        "cmd": ["python", "-m", "agents.logistics.farm.server", "--no-reload"],
        "ready_pattern": r"Agent ready",
    },
    "accountant": {
        "cmd": ["python", "-m", "agents.logistics.accountant.server", "--no-reload"],
        "ready_pattern": r"Agent ready",
    },
    "shipper": {
        "cmd": ["python", "-m", "agents.logistics.shipper.server", "--no-reload"],
        "ready_pattern": r"Agent ready",
    },
    "helpdesk": {
        "cmd": ["python", "-m", "agents.logistics.helpdesk.server", "--no-reload"],
        "ready_pattern": r"Agent ready",
    },
    # supply chain commitment agents (the Buyer runs in-process, see
    # ``supply_chain_buyer_client``). The suppliers share one module and are
    # told apart by SUPPLIER_ID; AGENT_PORT is their default, set explicitly.
    "supply-chain-supplier-a": {
        "cmd": ["python", "-m", "agents.supply_chain.supplier.server"],
        "ready_pattern": r"Agent ready",
        "env": {"SUPPLIER_ID": "a", "AGENT_PORT": "9096"},
    },
    "supply-chain-supplier-b": {
        "cmd": ["python", "-m", "agents.supply_chain.supplier.server"],
        "ready_pattern": r"Agent ready",
        "env": {"SUPPLIER_ID": "b", "AGENT_PORT": "9097"},
    },
    "supply-chain-supplier-c": {
        "cmd": ["python", "-m", "agents.supply_chain.supplier.server"],
        "ready_pattern": r"Agent ready",
        "env": {"SUPPLIER_ID": "c", "AGENT_PORT": "9098"},
    },
    "supply-chain-logistics": {
        "cmd": ["python", "-m", "agents.supply_chain.logistics.server"],
        "ready_pattern": r"Agent ready",
        "env": {"AGENT_PORT": "9099"},
    },
}

_ACTIVE_RUNNERS = []

# ---------------- utils ----------------


def _base_env():
    # Use test env: SDK on so spans are recording (avoids NonRecordingSpan.attributes error).
    #
    # Agents run as host subprocesses but Docker Compose .env often uses service hostnames
    # (slim, nats). Those do not resolve on the host, so A2A startup never reaches "Agent ready".
    # Force loopback to match published compose ports (slim 46357, nats 4222).
    return {
        **os.environ,
        "PYTHONPATH": str(LUNGO_DIR),
        "FARM_BROADCAST_TOPIC": "farm_broadcast",
        "OTEL_SDK_DISABLED": os.environ.get("OTEL_SDK_DISABLED", "false"),
        "OTLP_HTTP_ENDPOINT": os.environ.get(
            "OTLP_HTTP_ENDPOINT", "http://127.0.0.1:4318"
        ),
        "PYTHONUNBUFFERED": "1",
        "PYTHONFAULTHANDLER": "1",
        "TRANSPORT_SERVER_ENDPOINT": os.environ.get(
            "TRANSPORT_SERVER_ENDPOINT", "http://127.0.0.1:46357"
        ),
        "SLIM_SERVER": "127.0.0.1:46357",
        "NATS_SERVER": "127.0.0.1:4222",
        # CI has no SLIM_SHARED_SECRET; let the agents fall back to the placeholder.
        "SLIM_ALLOW_PLACEHOLDER_SECRET": os.environ.get(
            "SLIM_ALLOW_PLACEHOLDER_SECRET", "true"
        ),
    }


def _purge_modules(prefixes, keep=None):
    keep = set(keep or [])
    to_delete = [
        m
        for m in list(sys.modules)
        if any(m == p or m.startswith(p + ".") for p in prefixes)
        and m not in keep
        and not any(m.startswith(k + ".") for k in keep)
    ]
    for m in to_delete:
        sys.modules.pop(m, None)


def _purge_farm_card_modules():
    for m in list(sys.modules):
        if m.startswith("agents.farms.") and m.endswith(".card"):
            sys.modules.pop(m, None)


def _save_modules(prefixes):
    """Return a dict of module name -> module for all modules matching prefixes."""
    return {
        m: sys.modules[m]
        for m in list(sys.modules)
        if any(m == p or m.startswith(p + ".") for p in prefixes)
    }


def _restore_modules(saved):
    """Put saved modules back into sys.modules so other tests see the same state."""
    for name, mod in saved.items():
        sys.modules[name] = mod


def _wait_ready(client, path, timeout_s=30.0, poll_s=0.5):
    """Poll GET path until status 200 or timeout."""
    deadline = time.time() + timeout_s
    while time.time() < deadline:
        resp = client.get(path)
        if resp.status_code == 200:
            return
        time.sleep(poll_s)
    raise RuntimeError(f"Ready check {path} did not return 200 within {timeout_s}s")


# ---------------- session infra ----------------
# docker_helpers passes env=os.environ to compose so infra containers use the same env as the test (e.g. OTEL_SDK_DISABLED).
files = ["docker-compose.yaml"]
if Path("docker-compose.override.yaml").exists():
    files.append("docker-compose.override.yaml")

_session_docker_torn_down = False


def _teardown_session_docker():
    """Run docker compose down so session containers (slim, nats, grafana, etc.) are stopped. Idempotent."""
    global _session_docker_torn_down
    if _session_docker_torn_down or in_cluster_mode():
        return
    _session_docker_torn_down = True
    print(
        "--- Tearing down session Docker (slim, nats, otel-collector, clickhouse, grafana) ---"
    )
    down(files)


def _shutdown_otel_sdk():
    """Flush and shutdown OTEL/ioa_observe in this process before the collector stops.

    Metrics export uses a background thread; shut it down while localhost:4318 is still up.
    ioa_observe registers its own atexit flush - call this before ``docker compose down``.
    """
    global _otel_shutdown_done
    if _otel_shutdown_done:
        return
    _otel_shutdown_done = True

    timeout_millis = 30_000
    try:
        from opentelemetry import metrics, trace

        mp = metrics.get_meter_provider()
        if hasattr(mp, "force_flush"):
            mp.force_flush(timeout_millis=timeout_millis)
        if hasattr(mp, "shutdown"):
            mp.shutdown(timeout_millis=timeout_millis)

        try:
            from ioa_observe.sdk.tracing.tracing import TracerWrapper

            if hasattr(TracerWrapper, "instance"):
                # ioa_observe registers exit_handler with atexit, which runs after the
                # providers below are shut down: its session.end spans would hit a
                # stopped batch processor and log into streams pytest has already
                # closed ("--- Logging error ---"). Run it now, while the exporters
                # are alive, and drop the atexit registration.
                TracerWrapper.instance.exit_handler()
                atexit.unregister(TracerWrapper.instance.exit_handler)
            if getattr(TracerWrapper, "endpoint", None) and hasattr(
                TracerWrapper, "instance"
            ):
                TracerWrapper.instance.flush()
        except Exception:  # noqa: BLE001
            pass

        tp = trace.get_tracer_provider()
        if hasattr(tp, "force_flush"):
            tp.force_flush(timeout_millis=timeout_millis)
        if hasattr(tp, "shutdown"):
            tp.shutdown()
    except Exception:  # noqa: BLE001
        pass


# atexit is LIFO: register docker first so OTEL shutdown runs before compose down on abrupt exit.
atexit.register(_teardown_session_docker)
atexit.register(_shutdown_otel_sdk)


@pytest.fixture(scope="session", autouse=True)
def orchestrate_session_services():
    if in_cluster_mode():
        # The services and their infrastructure run in the cluster.
        yield
        return
    print("\n--- Setting up session level service integrations ---")
    down(files)
    remove_container_if_exists("lungo-slim")
    remove_container_if_exists("lungo-nats")
    remove_container_if_exists("lungo-otel-collector")
    remove_container_if_exists("lungo-clickhouse-server")
    remove_container_if_exists("grafana-lungo")
    setup_transports()
    setup_observability()
    setup_identity()
    print("--- Session level service setup complete. Tests can now run ---")
    yield
    _shutdown_otel_sdk()
    try:
        from huggingface_hub.utils import close_session

        close_session()
    except Exception:
        pass
    # Docker teardown runs from atexit after all OTEL/ioa_observe atexit hooks finish.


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


def _otlp_host_port() -> tuple[str, int]:
    parsed = urlparse(os.environ.get("OTLP_HTTP_ENDPOINT", "http://127.0.0.1:4318"))
    host = parsed.hostname or "127.0.0.1"
    port = parsed.port or 4318
    return host, port


def _wait_otlp_http_endpoint(timeout_s: float = 120.0) -> None:
    host, port = _otlp_host_port()
    print(f"--- Waiting for OTLP HTTP endpoint {host}:{port} ---")
    wait_for_tcp_port(host, port, timeout_s=timeout_s)


def _startup_otel_collector():
    up(files, ["otel-collector"])
    _wait_otlp_http_endpoint()


@pytest.fixture(scope="session", autouse=True)
def _drop_supervisor_modules_imported_at_collection():
    """Collection imports auction.shared / recruiter before integration monkeypatch."""
    for name in list(sys.modules):
        if name in (
            "agents.supervisors.auction.graph.shared",
            "agents.supervisors.recruiter.shared",
            "agents.supervisors.logistics.graph.shared",
        ) or name.startswith("agents.supervisors.recruiter"):
            sys.modules.pop(name, None)
    yield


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
        ready = "Started server process"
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


# ---------------- Open-Meteo stub (integration tests) ----------------


@pytest.fixture(scope="session")
def open_meteo_stub():
    server = OpenMeteoStubServer()
    server.start()
    try:
        yield server
    finally:
        server.stop()


# ---------------- generic agent fixture ----------------


@pytest.fixture(scope="function")
def agents_up(request, transport_config):
    """
    Start one or more registered agents via @pytest.mark.agents([...]).

        Farm agents (e.g. brazil-farm, colombia-farm, vietnam-farm) are started as
        local Python subprocesses (ProcessRunner), not as Docker services. Docker
        is used only for session-level infra: slim, nats, otel-collector,
        clickhouse-server, grafana. Each agent runs with env = _base_env() |
        transport_config (so it inherits the test run's environment, including
        LLM/LiteLLM vars if set). ``_base_env`` forces ``SLIM_SERVER`` and
        ``NATS_SERVER`` to loopback so subprocesses can reach published compose ports
        even when the shell ``.env`` uses Docker service hostnames.

    Example:
        @pytest.mark.agents(["brazil-farm", "weather-mcp"])
        def test_things(agents_up): ...
    """
    m = request.node.get_closest_marker("agents")
    agent_names = (
        (m.args[0] if m and m.args else m.kwargs.get("names", [])) if m else []
    )

    open_meteo_stub = None
    previous_stub_mode = None
    if "weather-mcp" in agent_names:
        open_meteo_stub = request.getfixturevalue("open_meteo_stub")
        stub_marker = request.node.get_closest_marker("open_meteo_stub")
        stub_mode = (
            stub_marker.args[0] if stub_marker and stub_marker.args else "success"
        )
        previous_stub_mode = open_meteo_stub.get_mode()
        open_meteo_stub.set_mode(stub_mode)

    runners: list[ProcessRunner] = []

    for name in agent_names:
        spec = AGENTS.get(name)
        if not spec:
            raise ValueError(f"Unknown agent: {name!r}. Add it to AGENTS dict.")

        env = _base_env()
        env.update(transport_config or {})
        env.update(spec.get("env", {}))

        if name == "weather-mcp":
            env["OPEN_METEO_BASE"] = open_meteo_stub.forecast_base_url()
        if name == "colombia-farm":
            fallback_marker = request.node.get_closest_marker("use_weather_fallback")
            if fallback_marker and fallback_marker.args:
                env["USE_WEATHER_FALLBACK"] = str(fallback_marker.args[0]).lower()
            else:
                env["USE_WEATHER_FALLBACK"] = os.environ.get(
                    "USE_WEATHER_FALLBACK", "false"
                )

        print(f"\n--- Starting {name} ---")
        runner = ProcessRunner(
            name=name,
            cmd=spec["cmd"],
            cwd=str(LUNGO_DIR),
            env=env,
            ready_pattern=spec.get("ready_pattern", r"Agent ready"),
            # A cold start (first run after the infra came up) can take longer than 60s.
            timeout_s=120.0,
            log_dir=Path(LUNGO_DIR) / ".pytest-logs",
        ).start()
        _ACTIVE_RUNNERS.append(runner)

        try:
            runner.wait_ready()
        except TimeoutError:
            print(f"--- {name} logs: {runner.log_path}")
            runner.stop()
            for started in runners:
                print(f"--- Stopping {started.name} ---")
                started.stop()
            raise

        print(f"--- {name} ready (logs: {runner.log_path}) ---")
        runners.append(runner)

    try:
        yield
    finally:
        if open_meteo_stub is not None and previous_stub_mode is not None:
            open_meteo_stub.set_mode(previous_stub_mode)
        for r in runners:
            print(f"--- Stopping {r.name} ---")
            r.stop()


# ---------------- http client ----------------


async def _close_llm_http_clients():
    """Close the LLM libraries' process-wide async HTTP clients (see the caller)."""
    import gc

    import httpx

    try:
        import litellm

        await litellm.close_litellm_async_clients()
        litellm.in_memory_llm_clients_cache.flush_cache()
    except Exception:  # noqa: BLE001
        pass

    # langchain-openai (used when LITELLM_PROXY_* is set) caches default async
    # httpx clients in an lru_cache that never closes them. The cache cannot be
    # enumerated, so close every still-open client and clear the cache so the next
    # test builds fresh ones instead of reusing closed ones.
    try:
        from langchain_openai.chat_models import _client_utils

        _client_utils._cached_async_httpx_client.cache_clear()
    except Exception:  # noqa: BLE001
        pass
    for obj in gc.get_objects():
        if isinstance(obj, httpx.AsyncClient) and not obj.is_closed:
            try:
                await obj.aclose()
            except Exception:  # noqa: BLE001
                pass


def _close_llm_clients_on_app_loop(client):
    """Close the LLM HTTP clients on the TestClient's own event loop.

    The supervisors make their LLM calls on the loop that ``TestClient`` runs in a
    background thread, so the pooled connections to the LLM endpoint belong to that
    loop, while the clients holding them live in process-wide caches (litellm,
    langchain-openai) that outlive it. Left open, they surface at session end as
    unclosed socket/transport ResourceWarnings (an error under
    ``filterwarnings = ["error"]``). They must be closed on the loop that owns
    them, i.e. before the ``TestClient`` context exits.
    """
    try:
        client.portal.call(_close_llm_http_clients)
    except Exception:  # noqa: BLE001
        pass


RECRUITER_TESTS_COMPOSE = "tests/integration/docker-compose.recruiter-tests.yaml"
RECRUITER_SERVICE_URL = "http://localhost:8881"
DIRECTORY_ADDRESS = "127.0.0.1:8888"


def _wait_http(url: str, timeout_s: float = 120.0, poll_s: float = 1.0) -> None:
    """Wait until a URL answers 200, for services without a healthcheck."""
    import urllib.error
    import urllib.request

    deadline = time.time() + timeout_s
    last = None
    while time.time() < deadline:
        try:
            with urllib.request.urlopen(url, timeout=5) as response:
                if response.status == 200:
                    return
        except (urllib.error.URLError, OSError) as error:
            last = error
        time.sleep(poll_s)
    raise RuntimeError(f"{url} did not answer 200 within {timeout_s}s (last: {last})")


def _push_oasf_records() -> None:
    """Publish the farm records to the directory with the repository script."""
    import subprocess

    result = subprocess.run(
        [
            str(LUNGO_DIR / "scripts" / "push_oasf_records.sh"),
            "--server-addr",
            DIRECTORY_ADDRESS,
        ],
        capture_output=True,
        text=True,
        cwd=LUNGO_DIR,
    )
    if result.returncode != 0:
        raise RuntimeError(
            "push_oasf_records.sh failed (needs dirctl and jq on PATH and network "
            f"access for the OASF schema):\n{result.stdout}\n{result.stderr}"
        )


def _recruiter_project_name() -> str:
    """A compose project of its own, named from this clone.

    The default project (``lungo``) is the one a developer runs by hand, with a
    zot volume of directory records that a test must neither write to nor
    remove. Two clones get two projects, so they do not meet either.
    """
    import hashlib

    return "lungo-rt-" + hashlib.sha1(str(LUNGO_DIR).encode()).hexdigest()[:8]


@contextlib.contextmanager
def _recruiter_compose_env():
    """The compose project and profile of the recruiter stack, for one block.

    Both are restored afterwards: a profile left in COMPOSE_PROFILES would make
    the session teardown of the default project reach the recruiter services.
    """
    names = ("COMPOSE_PROJECT_NAME", "COMPOSE_PROFILES")
    saved = {name: os.environ.get(name) for name in names}
    os.environ["COMPOSE_PROJECT_NAME"] = _recruiter_project_name()
    os.environ["COMPOSE_PROFILES"] = "recruiter"
    try:
        yield
    finally:
        for name, value in saved.items():
            if value is None:
                os.environ.pop(name, None)
            else:
                os.environ[name] = value


@pytest.fixture(scope="session")
def recruiter_stack():
    """Directory stack and recruiter service for the recruiter prompts.

    Starts postgres, zot and the directory API server, publishes the farm
    records, then starts the recruiter service in Docker with the model
    settings of the test process. The recruiter reaches the model at
    ``LLM_PROXY_CONTAINER_URL`` when a test proxy runs (``tests/conftest.py``
    binds it beyond loopback for that), and at the configured proxy
    otherwise. The stack runs under its own compose project and is removed,
    volumes included, when the session ends.
    """
    base_url = os.environ.get("LLM_PROXY_CONTAINER_URL") or os.environ.get(
        "LITELLM_PROXY_BASE_URL"
    )
    missing = [
        name
        for name, value in (
            ("LITELLM_PROXY_BASE_URL (or LLM_PROXY_CONTAINER_URL)", base_url),
            ("LITELLM_PROXY_API_KEY", os.environ.get("LITELLM_PROXY_API_KEY")),
            ("LLM_MODEL", os.environ.get("LLM_MODEL")),
        )
        if not value
    ]
    if missing:
        pytest.fail(
            "the recruiter service runs in Docker and needs a model proxy: "
            f"{', '.join(missing)} is not set"
        )
    os.environ["RECRUITER_TEST_LLM_BASE_URL"] = base_url
    stack_files = [*files, RECRUITER_TESTS_COMPOSE]

    try:
        with _recruiter_compose_env():
            up(stack_files, ["postgres", "zot", "dir-api-server"])
        _push_oasf_records()
        with _recruiter_compose_env():
            up(stack_files, ["recruiter"])
        _wait_http(f"{RECRUITER_SERVICE_URL}/.well-known/agent.json")
        yield
    finally:
        with _recruiter_compose_env():
            # What the service said, for a failed run: pytest shows this
            # output with the failing test, and hides it otherwise.
            _compose_logs(stack_files, "recruiter", tail=300)
            down(stack_files)


@pytest.fixture
def recruiter_supervisor_client(transport_config, monkeypatch, recruiter_stack):
    for k, v in _base_env().items():
        monkeypatch.setenv(k, str(v))
    for k, v in transport_config.items():
        monkeypatch.setenv(k, v)
    monkeypatch.setenv("RECRUITER_AGENT_URL", RECRUITER_SERVICE_URL)
    # The directory records carry http://0.0.0.0:<port>; the supervisor runs on the host.
    monkeypatch.setenv("DISCOVERED_AGENT_HOST", "localhost")

    prefixes = [
        "agents.supervisors.recruiter",
        "common.a2a_transport_config",
        "config.config",
    ]
    saved = _save_modules(prefixes)
    try:
        # Drop the other supervisors so SLIM native state is not shared.
        for m in list(sys.modules):
            if m.startswith(
                ("agents.supervisors.auction", "agents.supervisors.logistics")
            ):
                sys.modules.pop(m, None)
        _purge_modules(prefixes)

        import importlib

        import agents.supervisors.recruiter.main as recruiter_main

        importlib.reload(recruiter_main)
        with TestClient(recruiter_main.app) as client:
            _wait_ready(client, "/v1/ready", timeout_s=120.0)
            yield client
            _close_llm_clients_on_app_loop(client)
    finally:
        _purge_modules(prefixes)
        _restore_modules(saved)


def _start_uvicorn(name, app, port, env, timeout_s=120.0):
    """Run ``uvicorn <app>`` from the lungo directory as a host process."""
    runner = ProcessRunner(
        name=name,
        cmd=[
            "python",
            "-m",
            "uvicorn",
            app,
            "--host",
            "127.0.0.1",
            "--port",
            str(port),
        ],
        cwd=str(LUNGO_DIR),
        env=env,
        ready_pattern="Application startup complete",
        timeout_s=timeout_s,
        log_dir=Path(LUNGO_DIR) / ".pytest-logs",
    ).start()
    _ACTIVE_RUNNERS.append(runner)
    try:
        runner.wait_ready()
    except TimeoutError:
        runner.stop()
        raise
    return runner


@pytest.fixture
def ui_servers(transport_config):
    """The backends of one group as real HTTP servers, for the UI tests.

    A browser cannot reach the in-process supervisor clients. This starts the
    agentic workflows API server (the catalog of the workflows) and the
    supervisor of the group in ``UI_SERVE_GROUP`` (default ``auction``), each
    on a free port, both answering to the origin of the frontend in
    ``UI_FRONTEND_ORIGIN``. Yields the URLs and the ``VITE_*`` variables with
    which the frontend finds them. The agents of the group are started by
    ``agents_up``, the other services of the group by its ``services``.
    """
    from llm_testkit.serve import free_port

    from tests.integration import _prompt_support as support

    group = support.GROUPS[os.environ.get("UI_SERVE_GROUP", "auction")]
    key = os.environ.get("WORKFLOW_API_KEY") or "TheAnswerIs42"
    env = {**_base_env(), **transport_config, "WORKFLOW_API_KEY": key}
    origin = os.environ.get("UI_FRONTEND_ORIGIN")
    if origin:
        env["CORS_ALLOWED_ORIGINS"] = origin
    api_port = free_port()
    group_port = free_port()
    while group_port == api_port:  # the system may hand out a closed port again
        group_port = free_port()
    api_url = f"http://127.0.0.1:{api_port}"
    group_url = f"http://127.0.0.1:{group_port}"
    started = []
    try:
        started.append(
            _start_uvicorn(
                "agentic-workflows-api",
                "api.agentic_workflows.server:app",
                api_port,
                env,
            )
        )
        started.append(
            _start_uvicorn(
                f"{group.name}-supervisor",
                group.server_app,
                group_port,
                {**env, "WORKFLOW_API_URL": api_url},
            )
        )
        _wait_http(group_url + group.ready_path, timeout_s=180.0)
        yield {
            "group": group.name,
            "urls": {"agentic_workflows": api_url, group.name: group_url},
            "frontend_env": {
                group.frontend_env: group_url,
                "VITE_AGENTIC_WORKFLOWS_API_URL": api_url,
                "VITE_AGENTIC_WORKFLOWS_API_KEY": key,
            },
        }
    finally:
        for runner in reversed(started):
            runner.stop()


@pytest.fixture
def auction_supervisor_client(transport_config, monkeypatch):
    for k, v in _base_env().items():
        monkeypatch.setenv(k, str(v))
    for k, v in transport_config.items():
        monkeypatch.setenv(k, v)

    prefixes = [
        "agents.supervisors.auction",
        "common.a2a_transport_config",
        "config.config",
    ]
    saved = _save_modules(prefixes)
    try:
        # Unit tests may import recruiter/logistics shared + A2AClientFactory before
        # integration runs; drop them so SLIM native state is not shared.
        for m in list(sys.modules):
            if m.startswith(
                ("agents.supervisors.recruiter", "agents.supervisors.logistics")
            ):
                sys.modules.pop(m, None)

        # Farm cards bake SLIM_SERVER/NATS_SERVER into AgentInterface URLs at import
        # time; drop them so each test reloads with loopback from _base_env().
        _purge_farm_card_modules()
        _purge_modules(prefixes)

        import importlib

        import agents.supervisors.auction.main as auction_main

        importlib.reload(auction_main)
        app = auction_main.app
        with TestClient(app) as client:
            _wait_ready(client, "/ready")
            yield client
            _close_llm_clients_on_app_loop(client)
    finally:
        _purge_modules(prefixes)
        _purge_farm_card_modules()
        _restore_modules(saved)


@pytest.fixture
def pattern_chat_client():
    """The agentic workflows API as a uvicorn subprocess, for the chat of a pattern.

    A TestClient buffers a streamed response and breaks the async LiteLLM client
    of ADK, so the server runs as a process of its own. It inherits the
    environment, with the model (the recording proxy, the replay or the real
    one) the plugin exported.
    """
    import subprocess

    import httpx
    from tests.helpers.agentic_uvicorn_helpers import (
        assert_lungo_package_layout,
        free_tcp_port,
        start_agentic_uvicorn,
        wait_health,
    )
    from tests.helpers.workflow_api_auth import workflow_api_auth_headers

    assert_lungo_package_layout()
    port = free_tcp_port()
    base_url = f"http://127.0.0.1:{port}"
    proc = start_agentic_uvicorn(port)
    try:
        wait_health(base_url)
        with httpx.Client(
            base_url=base_url,
            timeout=httpx.Timeout(120.0),
            trust_env=False,
            headers=workflow_api_auth_headers(),
        ) as client:
            yield client
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()


@pytest.fixture
def logistics_supervisor_client(transport_config, monkeypatch):
    for k, v in _base_env().items():
        monkeypatch.setenv(k, str(v))
    for k, v in transport_config.items():
        monkeypatch.setenv(k, v)

    prefixes = ["agents.supervisors.logistics", "config.config"]
    saved = _save_modules(prefixes)
    try:
        _purge_modules(prefixes)

        import importlib

        import agents.supervisors.logistics.main as logistics_main

        importlib.reload(logistics_main)

        app = logistics_main.app
        with TestClient(app) as client:
            _wait_ready(client, "/v1/health")
            yield client
            _close_llm_clients_on_app_loop(client)
    finally:
        _purge_modules(prefixes)
        _restore_modules(saved)


@pytest.fixture
def supply_chain_buyer_client(transport_config, monkeypatch, tmp_path):
    """The Supply Chain Commitment Buyer's HTTP app, run in-process.

    Run directories go to ``tmp_path``, so a test never writes
    into ``runs/supply_chain``. The Buyer builds its runner in the background;
    the fixture waits for it, which needs no other agent (``/v1/health`` is the
    check that needs the Logistics agent).
    """
    for k, v in _base_env().items():
        monkeypatch.setenv(k, str(v))
    for k, v in transport_config.items():
        monkeypatch.setenv(k, v)
    monkeypatch.setenv("SUPPLY_CHAIN_RUN_DIR", str(tmp_path / "runs"))
    # Quiet the workflow event emitter: no Workflow API runs in these tests.
    monkeypatch.setenv("EMIT_WORKFLOW_EVENTS", "false")

    prefixes = [
        "agents.supervisors.supply_chain",
        "agents.supply_chain",
        "config.config",
    ]
    saved = _save_modules(prefixes)
    try:
        _purge_modules(prefixes)

        import importlib

        import agents.supervisors.supply_chain.main as buyer_main

        importlib.reload(buyer_main)

        with TestClient(buyer_main.app) as client:
            deadline = time.time() + 60.0
            while time.time() < deadline:
                if getattr(client.app.state, "supply_chain_runner", None):
                    break
                time.sleep(0.5)
            else:
                raise RuntimeError("Supply chain runner was not built within 60s")
            # Where the runs are written, for the check that each run leaves one
            # directory with its files.
            client.runs_dir = tmp_path / "runs"
            yield client
            _close_llm_clients_on_app_loop(client)
    finally:
        _purge_modules(prefixes)
        _restore_modules(saved)


@pytest.fixture
def helpdesk_client(transport_config, monkeypatch):
    for k, v in _base_env().items():
        monkeypatch.setenv(k, str(v))
    for k, v in transport_config.items():
        monkeypatch.setenv(k, v)

    prefixes = ["agents.logistics.helpdesk", "config.config"]
    saved = _save_modules(prefixes)
    try:
        _purge_modules(prefixes)

        import importlib

        import agents.logistics.helpdesk.server as helpdesk_server

        importlib.reload(helpdesk_server)

        from fastapi.testclient import TestClient

        app = helpdesk_server.app
        with TestClient(app) as client:
            yield client
    finally:
        _purge_modules(prefixes)
        _restore_modules(saved)


@pytest.fixture
def logistics_shipper_client(transport_config, monkeypatch):
    for k, v in _base_env().items():
        monkeypatch.setenv(k, str(v))
    for k, v in transport_config.items():
        monkeypatch.setenv(k, v)

    prefixes = ["agents.logistics.shipper", "config.config"]
    saved = _save_modules(prefixes)
    try:
        _purge_modules(prefixes)

        import importlib

        import agents.logistics.shipper.server as shipper_server

        importlib.reload(shipper_server)

        from fastapi.testclient import TestClient

        app = shipper_server.app
        with TestClient(app) as client:
            yield client
    finally:
        _purge_modules(prefixes)
        _restore_modules(saved)


@pytest.fixture
def logistics_farm_client(transport_config, monkeypatch):
    for k, v in _base_env().items():
        monkeypatch.setenv(k, str(v))
    for k, v in transport_config.items():
        monkeypatch.setenv(k, v)

    prefixes = ["agents.logistics.farm", "config.config"]
    saved = _save_modules(prefixes)
    try:
        _purge_modules(prefixes)

        import importlib

        import agents.logistics.farm.server as farm_server

        importlib.reload(farm_server)

        from fastapi.testclient import TestClient

        app = farm_server.app
        with TestClient(app) as client:
            yield client
    finally:
        _purge_modules(prefixes)
        _restore_modules(saved)


@pytest.fixture
def logistics_accountant_client(transport_config, monkeypatch):
    for k, v in _base_env().items():
        monkeypatch.setenv(k, str(v))
    for k, v in transport_config.items():
        monkeypatch.setenv(k, v)

    prefixes = ["agents.logistics.accountant", "config.config"]
    saved = _save_modules(prefixes)
    try:
        _purge_modules(prefixes)

        import importlib

        import agents.logistics.accountant.server as accountant_server

        importlib.reload(accountant_server)

        from fastapi.testclient import TestClient

        app = accountant_server.app
        with TestClient(app) as client:
            yield client
    finally:
        _purge_modules(prefixes)
        _restore_modules(saved)


@pytest.fixture
def loopback_mcp_client(transport_config, monkeypatch):
    """Reload MCP client so host-side call_mcp_tool uses loopback transport env.

    Agent subprocesses get loopback SLIM/NATS from ``_base_env()`` in
    ``agents_up``; without this fixture the pytest process keeps import-time
    ``mcp_endpoint`` (often ``http://slim:46357`` from compose ``.env``).
    """
    for k, v in _base_env().items():
        monkeypatch.setenv(k, str(v))
    for k, v in transport_config.items():
        monkeypatch.setenv(k, v)

    prefixes = ["common.mcp_client", "config.config"]
    saved = _save_modules(prefixes)
    try:
        _purge_modules(prefixes)

        import common.mcp_client.client as mcp_client_mod

        yield mcp_client_mod.call_mcp_tool
    finally:
        _purge_modules(prefixes)
        _restore_modules(saved)


def pytest_sessionfinish(session, exitstatus) -> None:  # noqa: ARG001
    _shutdown_otel_sdk()
