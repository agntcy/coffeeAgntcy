"""The Open-Meteo stub can be started on a chosen address and run as a program,
which is how the kind tests serve it from a container."""

import json
import socket
import subprocess
import sys
import urllib.request
from pathlib import Path

from tests.integration.helpers.open_meteo_stub import OpenMeteoStubServer

STUB = Path(__file__).parents[1] / "integration" / "helpers" / "open_meteo_stub.py"


def free_port() -> int:
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def test_start_binds_the_given_host_and_port():
    port = free_port()
    stub = OpenMeteoStubServer()
    stub.start(host="127.0.0.1", port=port)
    try:
        assert stub.port == port
        assert stub.forecast_base_url() == f"http://127.0.0.1:{port}/v1/forecast"
    finally:
        stub.stop()


def test_run_as_a_program_it_serves_the_forecast_until_stopped():
    port = free_port()
    process = subprocess.Popen(
        [sys.executable, str(STUB), "--host", "127.0.0.1", "--port", str(port)],
        stdout=subprocess.PIPE,
        text=True,
    )
    try:
        assert "serving" in process.stdout.readline()
        with urllib.request.urlopen(f"http://127.0.0.1:{port}/v1/forecast") as response:
            assert json.loads(response.read())["current_weather"]["temperature"] == 22.0
    finally:
        process.terminate()
        process.wait(timeout=10)
        process.stdout.close()
