# Copyright AGNTCY Contributors (https://github.com/agntcy)
# SPDX-License-Identifier: Apache-2.0

"""Unit tests for the helpers that start servers in the integration tests."""

import pytest

from tests.integration.helpers import startup


class FakeProcess:
    def __init__(self, exit_code=None):
        self.exit_code = exit_code

    def poll(self):
        return self.exit_code


def test_require_executable_names_the_binary_and_the_hint(monkeypatch):
    monkeypatch.setattr(startup.shutil, "which", lambda name: None)

    with pytest.raises(RuntimeError, match="dir-mcp.*task setup"):
        startup.require_executable("dir-mcp", "run `task setup`")


def test_require_executable_passes_when_found(monkeypatch):
    monkeypatch.setattr(startup.shutil, "which", lambda name: f"/bin/{name}")

    startup.require_executable("dir-mcp", "run `task setup`")


def test_wait_until_ready_returns_when_ready():
    startup.wait_until_ready(FakeProcess(), lambda: True, timeout=1, interval=0)


def test_wait_until_ready_fails_at_once_when_the_process_exited():
    with pytest.raises(RuntimeError, match="exited with code 3"):
        startup.wait_until_ready(
            FakeProcess(exit_code=3), lambda: False, timeout=30, interval=0
        )


def test_wait_until_ready_times_out_while_the_process_runs():
    with pytest.raises(TimeoutError, match="within 0.05s"):
        startup.wait_until_ready(
            FakeProcess(), lambda: False, timeout=0.05, interval=0.01
        )
