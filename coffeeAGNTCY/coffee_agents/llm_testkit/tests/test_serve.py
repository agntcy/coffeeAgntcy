"""The signalling between a serving pytest run and the Node process that drives it."""

import json
import os
import subprocess
import sys
import threading
import time

import pytest

from llm_testkit.serve import free_port, serve_request, wait_for_stop, write_ready


def test_no_serve_request_without_the_environment_variable(monkeypatch):
    monkeypatch.delenv("UI_SERVE_READY_FILE", raising=False)

    assert serve_request() is None


def test_the_serve_request_names_the_ready_file_and_the_stop_file(monkeypatch, tmp_path):
    ready = tmp_path / "ready.json"
    monkeypatch.setenv("UI_SERVE_READY_FILE", str(ready))

    request = serve_request()

    assert request.ready_file == ready
    assert request.stop_file == tmp_path / "ready.json.stop"


def test_the_parent_pid_comes_from_the_environment(monkeypatch, tmp_path):
    monkeypatch.setenv("UI_SERVE_READY_FILE", str(tmp_path / "r.json"))
    monkeypatch.setenv("UI_SERVE_PARENT_PID", "4242")

    assert serve_request().parent_pid == 4242


def test_write_ready_writes_complete_json_and_leaves_no_temporary_file(tmp_path):
    ready = tmp_path / "ready.json"

    write_ready(ready, {"urls": {"exchange": "http://127.0.0.1:1"}, "prompts": []})

    assert json.loads(ready.read_text())["urls"]["exchange"] == "http://127.0.0.1:1"
    assert [p.name for p in tmp_path.iterdir()] == ["ready.json"]


def test_write_ready_replaces_an_older_file(tmp_path):
    ready = tmp_path / "ready.json"
    ready.write_text("stale")

    write_ready(ready, {"a": 1})

    assert json.loads(ready.read_text()) == {"a": 1}


def test_wait_for_stop_returns_when_the_stop_file_appears(tmp_path):
    stop = tmp_path / "x.stop"
    threading.Timer(0.3, stop.write_text, args=("",)).start()

    assert wait_for_stop(stop, timeout_s=10, poll_s=0.05) == "stop"


def test_wait_for_stop_returns_when_the_parent_is_gone(tmp_path):
    child = subprocess.Popen([sys.executable, "-c", "pass"])
    child.wait()

    assert wait_for_stop(tmp_path / "never.stop", parent_pid=child.pid, timeout_s=10, poll_s=0.05) == "parent-gone"


def test_a_live_parent_does_not_end_the_wait(tmp_path):
    started = time.time()

    reason = wait_for_stop(tmp_path / "never.stop", parent_pid=os.getpid(), timeout_s=0.4, poll_s=0.05)

    assert reason == "timeout" and time.time() - started >= 0.4


def test_wait_for_stop_gives_up_after_the_timeout(tmp_path):
    assert wait_for_stop(tmp_path / "never.stop", timeout_s=0.2, poll_s=0.05) == "timeout"


def test_free_port_returns_a_port_nobody_listens_on():
    import socket

    port = free_port()

    assert 1024 <= port <= 65535
    with socket.socket() as s:
        s.bind(("127.0.0.1", port))  # still free
