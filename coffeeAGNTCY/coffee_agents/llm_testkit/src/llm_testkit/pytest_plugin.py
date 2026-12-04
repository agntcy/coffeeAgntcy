"""pytest plugin: picks the model backend once per session.

Enable it in a project with ``pytest_plugins = ["llm_testkit.pytest_plugin"]``
in the top conftest. The project registers the ``llm`` marker itself in
``pyproject.toml`` (strict markers stay on).

- ``prompt_e2e`` marks a prompt test that runs in both modes. In real mode
  the plugin adds ``llm`` to it, so it falls under the CI exclusion.
- ``llm_backend`` is the session fixture with the chosen mode.
- ``--llm-record N`` has each prompt test send its prompt N times through a recording proxy
  that forwards to the real model named by ``LLM_RECORD_ENV_FILE`` (default:
  the project's ``.env``), and saves one recording per prompt to
  ``--llm-recordings-dir`` (default: ``tests/recordings``). The applications
  are pointed at the proxy through ``LITELLM_PROXY_BASE_URL`` and
  ``LITELLM_PROXY_API_KEY``, which is set before any test module is imported.
- ``llm_recorder`` and ``llm_samples`` are the fixtures a prompt test uses
  while recording: ``llm_recorder.begin(prompt_id)``, then a loop of
  ``llm_samples`` runs of the pipeline, each followed by
  ``llm_recorder.add_final(answer)``. Without ``--llm-record`` the recorder
  does nothing and ``llm_samples`` is 1.
"""

from __future__ import annotations

import os
import secrets
from pathlib import Path

import pytest
from dotenv import dotenv_values

from llm_testkit.backend import BackendChoice, choose_backend
from llm_testkit.proxy import ModelProxy
from llm_testkit.recorder import NullRecorder, Recorder

_CHOICE_KEY = pytest.StashKey[BackendChoice]()
_RECORDER_KEY = pytest.StashKey[Recorder | NullRecorder]()
_PROXY_KEY = pytest.StashKey[ModelProxy]()
_SAVED_ENV_KEY = pytest.StashKey[dict]()

RECORD_ENV_FILE_VARIABLE = "LLM_RECORD_ENV_FILE"

# Taken from the env file when the environment does not set them, because the
# model name is part of every request and the clone may have no .env of its own.
MODEL_SETTINGS = ("LLM_MODEL", "OPENAI_TEMPERATURE")

# Where the recording proxy binds. Set it to 0.0.0.0 when a container has to
# reach the proxy (the recruiter service runs in Docker); the plugin then also
# exports LLM_PROXY_CONTAINER_URL, the address a container uses for the host.
BIND_HOST_VARIABLE = "LLM_PROXY_BIND_HOST"
CONTAINER_URL_VARIABLE = "LLM_PROXY_CONTAINER_URL"
CONTAINER_HOST = "host.docker.internal"


def pytest_addoption(parser: pytest.Parser) -> None:
    group = parser.getgroup("llm_testkit")
    group.addoption(
        "--llm-record",
        type=int,
        default=0,
        metavar="N",
        help="record N samples of every prompt test through the real model",
    )
    group.addoption(
        "--llm-recordings-dir",
        default=None,
        help="where recordings are written (default: <rootdir>/tests/recordings)",
    )


def _start_recording(config: pytest.Config) -> None:
    samples = config.getoption("--llm-record")
    env_file = Path(
        os.environ.get(RECORD_ENV_FILE_VARIABLE) or config.rootpath / ".env"
    )
    values = {k: v for k, v in dotenv_values(env_file).items() if v}
    base = values.get("LITELLM_PROXY_BASE_URL") or os.environ.get("LITELLM_PROXY_BASE_URL")
    key = values.get("LITELLM_PROXY_API_KEY") or os.environ.get("LITELLM_PROXY_API_KEY")
    if not (base and key):
        raise pytest.UsageError(
            f"--llm-record={samples} needs LITELLM_PROXY_BASE_URL and "
            f"LITELLM_PROXY_API_KEY in {env_file} (or set {RECORD_ENV_FILE_VARIABLE})"
        )
    directory = Path(
        config.getoption("--llm-recordings-dir") or config.rootpath / "tests/recordings"
    )
    recorder = Recorder(directory, secrets=[key, base])
    bind_host = os.environ.get(BIND_HOST_VARIABLE) or "127.0.0.1"
    # A random key per session: the proxy forwards with the real upstream key,
    # so it must not answer a client that does not know this one.
    session_key = secrets.token_hex(16)
    proxy = ModelProxy(base, key, recorder.sink, host=bind_host, token=session_key)
    proxy.__enter__()
    # Applications read these when they build their model, so they must name
    # the recorder before the first test module is imported.
    names = (
        "LITELLM_PROXY_BASE_URL",
        "LITELLM_PROXY_API_KEY",
        CONTAINER_URL_VARIABLE,
        *MODEL_SETTINGS,
    )
    config.stash[_SAVED_ENV_KEY] = {name: os.environ.get(name) for name in names}
    os.environ["LITELLM_PROXY_BASE_URL"] = proxy.url
    os.environ["LITELLM_PROXY_API_KEY"] = session_key
    os.environ.pop(CONTAINER_URL_VARIABLE, None)
    if bind_host != "127.0.0.1":
        os.environ[CONTAINER_URL_VARIABLE] = f"http://{CONTAINER_HOST}:{proxy.port}"
    for name in MODEL_SETTINGS:
        if name not in os.environ and values.get(name):
            os.environ[name] = values[name]
    config.stash[_PROXY_KEY] = proxy
    config.stash[_RECORDER_KEY] = recorder
    config.stash[_CHOICE_KEY] = BackendChoice("real", f"--llm-record={samples}")


def pytest_unconfigure(config: pytest.Config) -> None:
    recorder = config.stash.get(_RECORDER_KEY, None)
    proxy = config.stash.get(_PROXY_KEY, None)
    if proxy is not None:
        proxy.__exit__(None, None, None)
        for name, value in config.stash[_SAVED_ENV_KEY].items():
            if value is None:
                os.environ.pop(name, None)
            else:
                os.environ[name] = value
    if isinstance(recorder, Recorder):
        recorder.save()


def pytest_configure(config: pytest.Config) -> None:
    config.addinivalue_line(
        "markers",
        "prompt_e2e: suggested prompt test that runs against the fake or the "
        "real model, and gets the llm marker in real mode",
    )
    if config.getoption("--llm-record") > 0:
        _start_recording(config)
        return
    dotenv = {
        k: v
        for k, v in dotenv_values(config.rootpath / ".env").items()
        if v is not None
    }
    try:
        config.stash[_CHOICE_KEY] = choose_backend(os.environ, dotenv)
    except ValueError as error:
        raise pytest.UsageError(str(error)) from error


def pytest_report_header(config: pytest.Config) -> str:
    choice = config.stash[_CHOICE_KEY]
    return f"llm backend: {choice.mode} ({choice.reason})"


def pytest_collection_modifyitems(
    config: pytest.Config, items: list[pytest.Item]
) -> None:
    if config.stash[_CHOICE_KEY].mode != "real":
        return
    for item in items:
        if item.get_closest_marker("prompt_e2e"):
            item.add_marker(pytest.mark.llm)


@pytest.fixture
def llm_samples(pytestconfig: pytest.Config) -> int:
    """How many times the test sends its prompt: N while recording, else 1.

    The test loops over it inside one run, so the agents start once, not once
    per sample.
    """
    return max(pytestconfig.getoption("--llm-record"), 1)


@pytest.fixture(scope="session")
def llm_recorder(pytestconfig: pytest.Config) -> Recorder | NullRecorder:
    return pytestconfig.stash.get(_RECORDER_KEY, NullRecorder())


@pytest.fixture(scope="session")
def llm_backend(pytestconfig: pytest.Config) -> BackendChoice:
    return pytestconfig.stash[_CHOICE_KEY]
