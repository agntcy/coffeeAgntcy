"""Serve mode: a pytest run that starts the real backends and waits for a UI test.

A Node Playwright run cannot use the pytest fixtures that start the agents, the
directory stack and the model proxy, so it starts a pytest run in serve mode
and talks to it through files:

- ``UI_SERVE_READY_FILE``: pytest writes the URLs of the running backends and
  the manifest of the served prompts here, once, when everything is ready.
- ``<ready file>.stop``: Node creates it when the browser tests are done, and
  pytest then tears everything down through its normal fixture teardown.
- ``UI_SERVE_PARENT_PID``: when that process is gone (Node crashed), pytest
  stops by itself, so containers and agents are not left behind.
"""

from __future__ import annotations

import json
import os
import socket
import tempfile
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Any

READY_FILE_VARIABLE = "UI_SERVE_READY_FILE"
PARENT_PID_VARIABLE = "UI_SERVE_PARENT_PID"

# A serve run that nobody stops ends by itself after this long.
DEFAULT_TIMEOUT_SECONDS = 4 * 60 * 60


@dataclass(frozen=True)
class ServeRequest:
    ready_file: Path
    stop_file: Path
    parent_pid: int | None


def serve_request() -> ServeRequest | None:
    """The serve request of this run, or None when it is an ordinary run."""
    value = os.environ.get(READY_FILE_VARIABLE)
    if not value:
        return None
    ready = Path(value)
    parent = os.environ.get(PARENT_PID_VARIABLE)
    return ServeRequest(
        ready_file=ready,
        stop_file=ready.with_name(ready.name + ".stop"),
        parent_pid=int(parent) if parent else None,
    )


def write_ready(path: Path, payload: dict[str, Any]) -> None:
    """Write the ready file so a reader never sees half of it."""
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    handle, temporary = tempfile.mkstemp(dir=path.parent, prefix=path.name, suffix=".tmp")
    try:
        with os.fdopen(handle, "w", encoding="utf-8") as stream:
            json.dump(payload, stream, indent=2)
        os.replace(temporary, path)
    except BaseException:
        Path(temporary).unlink(missing_ok=True)
        raise


def _alive(pid: int) -> bool:
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    return True


def wait_for_stop(
    stop_file: Path,
    parent_pid: int | None = None,
    timeout_s: float = DEFAULT_TIMEOUT_SECONDS,
    poll_s: float = 1.0,
) -> str:
    """Block until told to stop. Returns why: ``stop``, ``parent-gone`` or ``timeout``."""
    deadline = time.monotonic() + timeout_s
    while time.monotonic() < deadline:
        if Path(stop_file).exists():
            return "stop"
        if parent_pid is not None and not _alive(parent_pid):
            return "parent-gone"
        time.sleep(poll_s)
    return "timeout"


def free_port() -> int:
    """A port nobody listens on, chosen by the system (not a fixed one: a clone
    of this repository, or a stack a developer runs by hand, may hold the usual ones)."""
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]
