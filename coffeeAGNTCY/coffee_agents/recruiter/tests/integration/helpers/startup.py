# Copyright AGNTCY Contributors (https://github.com/agntcy)
# SPDX-License-Identifier: Apache-2.0

"""Checks and waits for the servers that the integration tests start."""

import shutil
import time
from typing import Callable, Protocol


class Process(Protocol):
    def poll(self) -> int | None: ...


def require_executable(name: str, hint: str) -> None:
    """Fail with the install hint when a binary the server needs is not on PATH."""
    if not shutil.which(name):
        raise RuntimeError(f"{name} is not on PATH ({hint})")


def wait_until_ready(
    process: Process,
    ready: Callable[[], bool],
    timeout: float,
    interval: float = 0.5,
) -> None:
    """Wait until ``ready()`` is true.

    A process that exits first fails at once with its exit code, instead of
    after the whole timeout, so the cause is not hidden behind "did not start".
    """
    deadline = time.monotonic() + timeout
    while True:
        exit_code = process.poll()
        if exit_code is not None:
            raise RuntimeError(
                f"process exited with code {exit_code} before it was ready "
                "(its output is in the captured output of the test)"
            )
        if ready():
            return
        if time.monotonic() >= deadline:
            raise TimeoutError(f"not ready within {timeout}s")
        time.sleep(interval)
