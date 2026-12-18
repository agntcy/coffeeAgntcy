"""pytest plugin: picks the model backend once per session.

Enable it in a project with ``pytest_plugins = ["llm_testkit.pytest_plugin"]``
in the top conftest. The project registers the ``llm`` marker itself in
``pyproject.toml`` (strict markers stay on).

- ``prompt_e2e`` marks a prompt test that runs in both modes. In real mode
  the plugin adds ``llm`` to it, so it falls under the CI exclusion.
- ``llm_backend`` is the session fixture with the chosen mode.
- ``llm_retries`` and ``llm_max_retry_rate`` say how often a failed sample is
  tried again (real model and recording only) and how many samples may need it.
- ``--llm-record N`` has each prompt test send its prompt N times through a recording proxy
  that forwards to the real model named by ``LLM_RECORD_ENV_FILE`` (default:
  the project's ``.env``), and saves one recording per prompt to
  ``--llm-recordings-dir`` (default: ``tests/recordings``). The applications
  are pointed at the proxy through ``LITELLM_PROXY_BASE_URL`` and
  ``LITELLM_PROXY_API_KEY``, which is set before any test module is imported.
- In fake mode (no real credentials, or CI) the plugin starts a replay proxy
  on the recordings of ``--llm-recordings-dir`` and points the applications
  at it, so the same prompt tests run with no model. ``LLM_REPLAY_MODE``
  (``modal``, the default, or ``sample``) and ``LLM_REPLAY_SEED`` choose how a
  response is picked. A request without a recording makes the session fail,
  even when an application swallowed the error.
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
from llm_testkit.proxy import ModelProxy, ReplayProxy
from llm_testkit.replay import MODES, ReplaySet
from llm_testkit.recorder import NullRecorder, Recorder, ScopeRecorder

_CHOICE_KEY = pytest.StashKey[BackendChoice]()
_RECORDER_KEY = pytest.StashKey[Recorder | NullRecorder]()
_PROXY_KEY = pytest.StashKey[ModelProxy | ReplayProxy]()
_SAVED_ENV_KEY = pytest.StashKey[dict]()
_REPLAY_SIZE_KEY = pytest.StashKey[tuple]()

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


def _recordings_directory(config: pytest.Config) -> Path:
    return Path(
        config.getoption("--llm-recordings-dir") or config.rootpath / "tests/recordings"
    )


def _start_replay(config: pytest.Config) -> None:
    directory = _recordings_directory(config)
    if not any(directory.glob("*.json")):
        return  # nothing to replay: the project has no prompt recordings yet
    mode = os.environ.get("LLM_REPLAY_MODE") or "modal"
    if mode not in MODES:
        raise pytest.UsageError(f"LLM_REPLAY_MODE must be one of {MODES}, got {mode!r}")
    seed = os.environ.get("LLM_REPLAY_SEED")
    replay = ReplaySet.from_directory(directory)
    bind_host = os.environ.get(BIND_HOST_VARIABLE) or "127.0.0.1"
    session_key = secrets.token_hex(16)
    proxy = ReplayProxy(
        replay,
        mode=mode,
        seed=int(seed) if seed else None,
        host=bind_host,
        token=session_key,
    )
    proxy.__enter__()
    names = (
        "LITELLM_PROXY_BASE_URL",
        "LITELLM_PROXY_API_KEY",
        CONTAINER_URL_VARIABLE,
        "LLM_MODEL",
    )
    config.stash[_SAVED_ENV_KEY] = {name: os.environ.get(name) for name in names}
    os.environ["LITELLM_PROXY_BASE_URL"] = proxy.url
    os.environ["LITELLM_PROXY_API_KEY"] = session_key
    os.environ.pop(CONTAINER_URL_VARIABLE, None)
    if bind_host != "127.0.0.1":
        os.environ[CONTAINER_URL_VARIABLE] = f"http://{CONTAINER_HOST}:{proxy.port}"
    # The model name is part of every request key, so ask for the recorded one.
    if len(replay.models) == 1:
        os.environ["LLM_MODEL"] = next(iter(replay.models))
    config.stash[_PROXY_KEY] = proxy
    config.stash[_REPLAY_SIZE_KEY] = (len(replay), mode)


def pytest_runtest_setup(item: pytest.Item) -> None:
    """A test is a new conversation: replay starts over from every sample."""
    proxy = item.config.stash.get(_PROXY_KEY, None)
    if isinstance(proxy, ReplayProxy):
        proxy.reset()


def pytest_sessionfinish(session: pytest.Session, exitstatus: int) -> None:
    proxy = session.config.stash.get(_PROXY_KEY, None)
    unknown = getattr(proxy, "unknown", None)
    if unknown and session.exitstatus == 0:
        session.exitstatus = 1


def pytest_terminal_summary(terminalreporter, exitstatus, config) -> None:
    unknown = getattr(config.stash.get(_PROXY_KEY, None), "unknown", None)
    if not unknown:
        return
    terminalreporter.section("llm replay: requests without a recording")
    for index, message in enumerate(unknown, start=1):
        terminalreporter.write_line(f"[{index}] {message}")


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
    if config.stash[_CHOICE_KEY].mode == "fake":
        _start_replay(config)


def pytest_report_header(config: pytest.Config) -> str:
    choice = config.stash[_CHOICE_KEY]
    line = f"llm backend: {choice.mode} ({choice.reason})"
    replay = config.stash.get(_REPLAY_SIZE_KEY, None)
    if replay is not None:
        line += f"; replaying {replay[0]} recorded requests ({replay[1]})"
    return line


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
def llm_retries(pytestconfig: pytest.Config) -> int:
    """How many times a failed sample is tried again: none in a replay (it
    answers the same every time), else ``LLM_SAMPLE_RETRIES`` (default 1)."""
    from llm_testkit.retry import configured_retries

    return configured_retries(replaying=pytestconfig.stash[_CHOICE_KEY].mode == "fake")


@pytest.fixture(scope="session")
def llm_max_retry_rate() -> float:
    """The share of samples that may need a retry (``LLM_MAX_RETRY_RATE``, default 10 percent)."""
    from llm_testkit.retry import configured_max_retry_rate

    return configured_max_retry_rate()


@pytest.fixture(scope="session")
def llm_recorder(pytestconfig: pytest.Config) -> Recorder | NullRecorder:
    recorder = pytestconfig.stash.get(_RECORDER_KEY, None)
    if recorder is not None:
        return recorder
    proxy = pytestconfig.stash.get(_PROXY_KEY, None)
    if isinstance(proxy, ReplayProxy):
        return ScopeRecorder(proxy)
    return NullRecorder()


@pytest.fixture(scope="session")
def llm_replay_control(pytestconfig: pytest.Config) -> dict[str, str] | None:
    """Where a client outside pytest (a browser test) can put a recording in
    scope and start a new conversation: the replay proxy and its session key,
    or None when the run does not replay."""
    proxy = pytestconfig.stash.get(_PROXY_KEY, None)
    if not isinstance(proxy, ReplayProxy):
        return None
    return {"url": proxy.url, "key": os.environ["LITELLM_PROXY_API_KEY"]}


@pytest.fixture(scope="session")
def llm_backend(pytestconfig: pytest.Config) -> BackendChoice:
    return pytestconfig.stash[_CHOICE_KEY]
