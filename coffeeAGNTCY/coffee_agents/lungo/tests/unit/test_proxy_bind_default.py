"""The lungo tests let the recruiter container reach the model proxy.

The recruiter service runs in Docker and reaches the proxy of the test process
at ``host.docker.internal``, which a proxy bound to 127.0.0.1 never answers
(the container then reports only ``Connection error``). ``tests/conftest.py``
therefore binds the proxy beyond loopback unless the developer chose a bind
host. The proxy still requires a random per-session key.
"""

import os
import subprocess
import sys
from pathlib import Path

LUNGO = Path(__file__).resolve().parents[2]

LOAD_CONFTEST = (
    "import importlib.util, os;"
    "spec = importlib.util.spec_from_file_location('lungo_conftest', 'tests/conftest.py');"
    "module = importlib.util.module_from_spec(spec);"
    "spec.loader.exec_module(module);"
    "print(os.environ.get('LLM_PROXY_BIND_HOST'))"
)


def bind_host_after_loading_the_conftest(**environment: str) -> str:
    env = {k: v for k, v in os.environ.items() if k != "LLM_PROXY_BIND_HOST"}
    env.update(environment)
    run = subprocess.run(
        [sys.executable, "-c", LOAD_CONFTEST],
        cwd=LUNGO,
        env=env,
        capture_output=True,
        text=True,
        check=True,
    )
    return run.stdout.strip().splitlines()[-1]


def test_the_proxy_binds_beyond_loopback_by_default():
    assert bind_host_after_loading_the_conftest() == "0.0.0.0"


def test_a_bind_host_chosen_by_the_developer_is_kept():
    assert bind_host_after_loading_the_conftest(LLM_PROXY_BIND_HOST="127.0.0.1") == "127.0.0.1"
